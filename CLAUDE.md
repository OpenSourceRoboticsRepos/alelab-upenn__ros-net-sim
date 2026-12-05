# CLAUDE.md

## What this is

ROS-NetSim (RA-L 2021, "ROS-NetSim: A Framework for the Integration of Robotic and Network
Simulators"). A ROS 1 (Melodic) framework that runs a robot/physics simulator and a network
simulator in lock-step. A **Network Coordinator** creates TUN interfaces (one per robot IP), so
real IP traffic from unmodified ROS applications is intercepted; each sync cycle it sends a
`PhysicsUpdate` (BEGIN) to the physics coordinator and a `NetworkUpdate` (BEGIN, with the
captured packets and the latest channel data) to the network simulator, waits for both END
replies, then writes back to the TUNs the packets the network simulator decided to deliver
(optionally corrupted with the returned bit-error rate).

## Layout (catkin packages)

- `protobuf_msgs/` -- `channel_data.proto`, `physics_update.proto`, `network_update.proto`;
  generates C++ (`protobuf_msgs_proto` lib, headers copied to devel) and Python modules.
- `network_coordinator/scripts/network_coordinator.py` -- `NetworkCoordinator` class: TUN
  setup via `sudo ip ...` (tuntap, policy routing tables 1.. and 101..), TUN reader threads,
  two protobuf client threads synchronised by `threading.Barrier`s, optional "driver"
  request/response relay. Stops when anything is typed on stdin. Needs root/NET_ADMIN.
- `physics_coordinator/` -- `gazebo_custom_main.cpp`: a custom gzserver main that loads a
  world + `libgazebo_ros_api_plugin`, waits for the models listed in rosparam
  `/gazebo_models`, then serves `/tmp/phy_server_socket` (UDS) and advances Gazebo
  `simulation_step_time_ms` (default 10 ms) per sync cycle, replying with model poses
  (x,y,z,qw,qx,qy,qz per node) and path segments from `/pathloss`.
  `scripts/gazebo_custom_server` is the wrapper (adds ROS plugins), launch file
  `custom_main_empty_world.launch`.
- `channel_simulator/` -- octomap ray-casting library + `segment_node` publishing
  `/pathloss` (`PathlossPairArray`) between all agent pairs from Gazebo model states.
- `example/` -- `cfg/example.yaml` (IPs 192.168.0.1/.2, sockets, timeouts) and two dummy
  simulators: `phy_sim_dummy.py` (random poses/paths) and `net_sim_dummy.py` (holds every
  packet to a known IP 500 ms, BER 1e-9).

The NS-3 network simulator side used in the paper is **not** in this repository.

## Build (README)

```
source /opt/ros/melodic/setup.bash
rosdep install -i --from-paths . -y
catkin init && catkin config --cmake-args -DPYTHON_EXECUTABLE=/usr/bin/python3
catkin build
```
Python 3 deps: PyYAML >= 5.1 (uses `yaml.FullLoader`), numpy, protobuf, pyquaternion.

## Run (README dummy test)

```
rosrun example net_sim_dummy.py example/cfg/example.yaml
rosrun example phy_sim_dummy.py example/cfg/example.yaml
sudo rosrun network_coordinator network_coordinator.py example/cfg/example.yaml
ping -I 192.168.0.1 192.168.0.2     # RTT ~1000 ms
```
`network_coordinator.py` is a plain module; the example scripts import it, so put
`network_coordinator/scripts` on `PYTHONPATH`.

## Docker (replication)

- `Dockerfile` (ros:melodic-ros-base-bionic + Gazebo 9 / gazebo_ros, rotated ROS apt key,
  PyYAML 5.4.1, catkin build with python3, `-j8`).
- `docker/run_demo.sh [dummy|gazebo|all]` -- headless demo, prints `[demo] RESULT: PASS|FAIL`.
  `dummy`: README test + 10 pings. `gazebo`: gazebo_custom_main (no GUI) with
  `docker/demo.world` (agent1 box, agent2 sphere dropped from 3 m) + net_sim_dummy + coordinator;
  checks Gazebo sim_time == sync_steps x 10 ms and ping delivery.
- `docker/coordinator_monitor.py` -- runs the upstream `NetworkCoordinator` unchanged with a
  monitor thread (sync steps, intercepted packets, poses decoded from ChannelData).
- ROS_IP/GAZEBO_IP/IGN_IP are pinned to 127.0.0.1, otherwise ign-transport multicast
  discovery leaks onto tun0/tun1 and is intercepted.

```
docker build --progress=plain -t osrr/alelab-upenn__ros-net-sim:demo .
docker run --rm --name osrr_rosnetsim --cap-add NET_ADMIN --device /dev/net/tun \
    -e ROS_DOMAIN_ID=125 -e ROS_MASTER_PORT=11425 osrr/alelab-upenn__ros-net-sim:demo
```
