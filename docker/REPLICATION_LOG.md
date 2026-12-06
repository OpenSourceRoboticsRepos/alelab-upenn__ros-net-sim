---
venue: RAL
year: 2021
repo: alelab-upenn__ros-net-sim
url: https://github.com/alelab-upenn/ros-net-sim
commit: e957c18
paper: "ROS-NetSim: A Framework for the Integration of Robotic and Network Simulators"
languages: Python, C++
ros: ROS 1 Melodic
upstream_docker: none
replication_files: CLAUDE.md, Dockerfile, .dockerignore, docker/run_demo.sh, docker/coordinator_monitor.py, docker/demo.world
base_image: ros:melodic-ros-base-bionic
gpu_required: "no"
data: synthetic
demo: README dummy-simulator test plus headless Gazebo physics coordinator (custom gzserver main) in lock-step with the dummy network simulator; ping 192.168.0.1->192.168.0.2 through the coordinator's TUN interfaces
run_command: docker build --progress=plain -t osrr/alelab-upenn__ros-net-sim:demo . && docker run --rm --name osrr_rosnetsim --cap-add NET_ADMIN --device /dev/net/tun -e ROS_DOMAIN_ID=125 -e ROS_MASTER_PORT=11425 osrr/alelab-upenn__ros-net-sim:demo
result: partial
result_detail: "dummy: 10/10 pings delivered, avg RTT 1005 ms (2x500 ms hold), 10958 sync steps in 15 s; Gazebo: 26740 sync steps = 267.40 s expected vs Gazebo sim_time 267.39 s, falling-sphere poses consistent, 10/10 pings avg RTT 1005 ms (reviewer: partial because the NS-3 network-simulator front-end used in the paper was not released; only the framework with its dummy network simulator was verified)"
fixes: rotated ROS apt key; PyYAML 5.4.1 via pip (yaml.FullLoader missing in bionic 3.12); network_coordinator/scripts on PYTHONPATH; call devel gazebo_custom_server directly (rosrun ambiguity); coordinator stdin kept open via fifo; IGN_IP/GAZEBO_IP/ROS_IP=127.0.0.1 to keep ign-transport multicast off the TUNs; NS-3 side not in repo
image_size: 1.97 GB
build_minutes: 3
work_minutes: 40
date: "2026-12-05"
---

## Summary

ROS-NetSim couples a physics simulator and a network simulator in lock-step through a
Python Network Coordinator that captures real IP traffic on TUN interfaces and exchanges
protobuf BEGIN/END time-step messages with both simulators over Unix sockets. The repository
contains the coordinator, a Gazebo-based physics coordinator (custom gzserver main), an
octomap channel simulator and two dummy simulators; the NS-3 network-simulator front-end
used in the paper was not released, so NS-3 was not built. Everything builds in a Melodic
image (catkin build with python3, all 6 packages succeed) and the headless demo passes:
the README dummy test reproduces the ~1000 ms ping RTT, and a Gazebo scenario shows exact
time synchronisation (Gazebo sim_time == sync steps x 10 ms).

## Repository

- Packages: `protobuf_msgs` (3 .proto files -> C++/Python), `network_coordinator`
  (Python, TUN + policy routing + barrier-synchronised protobuf clients), `physics_coordinator`
  (C++ Gazebo 9 custom main, UDS server `/tmp/phy_server_socket`), `channel_simulator`
  (C++ octomap ray casting, `/pathloss`), `example` (config + dummy simulators).
- README: ROS Melodic, `catkin build` with `-DPYTHON_EXECUTABLE=/usr/bin/python3`; test by
  running the two dummy simulators and the network coordinator (as root), then `ping -I
  192.168.0.1 192.168.0.2` (RTT ~1000 ms).
- No Dockerfile, no NS-3 code, no tests.

## Steps

1. Read README and sources. The coordinator needs root (calls `sudo ip ...`) and
   `/dev/net/tun`; inside Docker this works with `--cap-add NET_ADMIN --device /dev/net/tun`
   (the routing changes stay in the container netns). It stops when stdin is readable, so
   with `docker run` (stdin = /dev/null) it would exit immediately: the demo feeds its
   stdin from a fifo held open by a `sleep`, and writes to the fifo to stop it.
2. Dockerfile on `ros:melodic-ros-base-bionic`: replaced the expired ROS apt key, installed
   ros-melodic-gazebo-ros (Gazebo 9), octomap/octomap_msgs, protobuf, python3 catkin/empy,
   python3 numpy/protobuf, pyquaternion 0.9.9; `catkin build -j8` with python3 as in the
   README. Build succeeded first time (28 s for the workspace, ~2 min apt).
3. First run: `AttributeError: module 'yaml' has no attribute 'FullLoader'` in all three
   Python programs (bionic PyYAML 3.12) -> pip `PyYAML==5.4.1`. `rosrun physics_coordinator
   gazebo_custom_server` was ambiguous (src script and devel copy) -> call the devel copy.
   `from network_coordinator import NetworkCoordinator` in the example scripts is resolved by
   adding `network_coordinator/scripts` to PYTHONPATH (the catkin python package points to a
   non-existent directory).
4. Second run passed, but in the Gazebo scenario the coordinator intercepted ~16 extra IPv4
   packets/s: ign-transport multicast discovery (UDP 11317/11318) went out on tun0/tun1.
   Set `IGN_IP=GAZEBO_IP=ROS_IP=127.0.0.1` -> only the ping packets are intercepted.
5. Time-sync check: `/clock` is not published while the coordinator is frozen, so the demo
   SIGSTOPs the coordinator (Gazebo then blocks waiting for the next step), reads
   `sim_time` from `/gazebo/get_world_properties`, resumes and stops the coordinator, and
   compares with the coordinator's final step counter.
6. Added `docker/coordinator_monitor.py`, which runs the upstream `NetworkCoordinator`
   unchanged plus a thread logging sync steps, intercepted packets and the node poses decoded
   from the physics coordinator's ChannelData.

## Result

```
================ [demo] scenario 1: README dummy simulators ================
tun0             UP             192.168.0.1/32 ...
tun1             UP             192.168.0.2/32 ...
10 packets transmitted, 10 received, 0% packet loss, time 9048ms
rtt min/avg/max/mdev = 1003.311/1005.356/1009.773/1.846 ms
[monitor] t=15.0s sync_steps=10958 (+1702) packets_intercepted=20 n1=(5.99,12.90,5.66) n2=(4.37,16.42,3.20) paths=1
packets captured+delayed by net_sim_dummy: 20
[demo] dummy: PASS (RTT ~1000 ms = 2 x 500 ms hold by the dummy network simulator)
================ [demo] scenario 2: Gazebo physics coordinator (gzserver, headless) ================
10 packets transmitted, 10 received, 0% packet loss, time 9047ms
rtt min/avg/max/mdev = 1003.417/1005.056/1008.251/1.929 ms
[gazebo_custom_main] current gazebo simulation timestep: 0.001 s, desired simulation step time: 10 ms ... gazebo simulation will advance 10 iterations each sync cycle
[gazebo_custom_main] agent1 has spawned / agent2 has spawned / entering main simulation loop
packets captured+delayed by net_sim_dummy: 20
[monitor] t=2.0s sync_steps=18 (+18) packets_intercepted=0 n1=(-0.00,0.00,0.25) n2=(5.00,0.00,2.84) paths=0
[monitor] t=3.0s sync_steps=2328 (+2310) packets_intercepted=0 n1=(-0.00,0.00,0.25) n2=(5.00,0.00,0.25) paths=0
[monitor] FINAL sync_steps=26740 packets_intercepted=20 wall=29.6s
[demo] gazebo: sync steps=26740 -> expected Gazebo time 267.4 s; Gazebo sim_time (get_world_properties)=267.39 s
[demo] gazebo: agent2 final pose n2=(5.00,0.00,0.25) (dropped from z=3.00)
[demo] gazebo: PASS (Gazebo clock == sync steps x 10 ms, ping delivered)
[demo] RESULT: PASS
```

- Time synchronisation: each coordinator sync step advances Gazebo by exactly 10 ms (10 ODE
  iterations of 1 ms); after 26740 steps Gazebo reports 267.39 s (one step of offset from the
  pre-loop spawn step). The falling sphere is at z=2.84 after 18 steps (0.18 s), matching free
  fall 3 - 4.9*0.18^2 = 2.84 m, so the poses seen by the network side follow simulated, not
  wall-clock, time. Without traffic the loop runs at ~1700-2300 steps/s (17-23x real time);
  while a packet is held the dummy network simulator blocks 500 ms, which stalls the whole
  lock-step (that is how the 500 ms hold appears).
- Network stats: 20 packets (10 ICMP echo requests + 10 replies) intercepted on the TUNs,
  all 20 passed to the network simulator and delivered; 0% loss; RTT 1003-1010 ms (avg
  1005 ms) in both scenarios, matching the README's ~1000 ms.

## How to reproduce

```
git clone -b osrr-replication https://github.com/OpenSourceRoboticsRepos/alelab-upenn__ros-net-sim.git
cd alelab-upenn__ros-net-sim
docker build --progress=plain -t osrr/alelab-upenn__ros-net-sim:demo .
docker run --rm --name osrr_rosnetsim --cap-add NET_ADMIN --device /dev/net/tun \
    -e ROS_DOMAIN_ID=125 -e ROS_MASTER_PORT=11425 osrr/alelab-upenn__ros-net-sim:demo
# single scenario: append  /ws/src/ros-net-sim/docker/run_demo.sh dummy|gazebo
# env: PING_COUNT=10 SYNC_SECONDS=15
```
Total demo run time ~2 min. Build log: /data/ecervera/replication_scratch/alelab-upenn__ros-net-sim/build*.log.

## Limitations / notes

- **Reviewer note (result changed from success to partial):** the coupling framework works (time synchronization with Gazebo checked to 0.01 s over 267 s), but the NS-3 front-end of the paper's experiments is not in the repository, so the network results of the paper (802.11 links, packet loss/latency) cannot be reproduced.

- NS-3 is not in the repository (only the dummy network simulator, which delays packets to
  known IPs by 500 ms and returns BER 1e-9), so the paper's NS-3 experiments (802.11/
  realistic channel) cannot be reproduced; no NS-3 version was built.
- `channel_simulator/segment_node` needs an octomap of the environment (none bundled); it was
  built but not run, so `path_details` is empty in the Gazebo scenario.
- The "driver" relay (`do_driver_transfer`) is disabled in the example config and was not
  exercised.
- gzserver aborts with `receive: End of file` when the coordinator closes the socket at the end
  (no graceful shutdown in `gazebo_custom_main.cpp`); harmless for the demo.
- Requires `--cap-add NET_ADMIN --device /dev/net/tun`; the coordinator modifies routing rules
  (deletes `pref 0 lookup local`) only in the container's network namespace.
