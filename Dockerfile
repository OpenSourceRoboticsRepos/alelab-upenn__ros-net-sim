# ROS-NetSim (RA-L 2021) -- lock-step coupling of a robot (physics) simulator and a
# network simulator through a Network Coordinator that intercepts real IP traffic
# on TUN interfaces and exchanges protobuf time-step updates with both simulators.
# ROS 1 Melodic on Ubuntu 18.04 (as in the README), Gazebo 9 for the physics side.
#
# Build:
#   docker build --progress=plain -t osrr/alelab-upenn__ros-net-sim:demo .
#
# Run the headless demo (needs NET_ADMIN + /dev/net/tun because the network
# coordinator creates tun0/tun1 for 192.168.0.1/.2 inside the container netns):
#   docker run --rm --name osrr_rosnetsim --cap-add NET_ADMIN --device /dev/net/tun \
#       -e ROS_DOMAIN_ID=125 -e ROS_MASTER_PORT=11425 osrr/alelab-upenn__ros-net-sim:demo
#
# The demo (docker/run_demo.sh) runs two scenarios and prints "[demo] RESULT: PASS|FAIL":
#   1. dummy  : README test -- net_sim_dummy.py + phy_sim_dummy.py + network_coordinator.py,
#               ping 192.168.0.1 -> 192.168.0.2 through the coordinator (expect RTT ~1000 ms,
#               the dummy network simulator holds every packet 500 ms).
#   2. gazebo : the physics_coordinator (custom gzserver main, no GUI) steps Gazebo 10 ms
#               per sync cycle with two models (agent1, agent2), net_sim_dummy as network
#               simulator; reports sync steps vs Gazebo sim time and the ping stats.
# Options (env): DEMO=dummy|gazebo|all (default all), PING_COUNT=10, SYNC_SECONDS=15
# Single scenario: docker run ... osrr/alelab-upenn__ros-net-sim:demo /ws/src/ros-net-sim/docker/run_demo.sh gazebo
#
# NS-3 is NOT part of this repository: the paper's NS-3 network simulator front-end
# was not released, only the dummy network simulator, so no NS-3 is built here.

FROM ros:melodic-ros-base-bionic

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8

# ROS apt key was rotated in 2025; the base image's key is expired.
RUN rm -f /etc/apt/sources.list.d/ros1-latest.list /etc/apt/sources.list.d/ros*.list \
    && apt-get update && apt-get install -y --no-install-recommends curl gnupg2 ca-certificates \
    && curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | gpg --dearmor -o /usr/share/keyrings/ros-archive-keyring.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros/ubuntu bionic main" \
         > /etc/apt/sources.list.d/ros1.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        ros-melodic-gazebo-ros ros-melodic-gazebo-msgs \
        ros-melodic-octomap ros-melodic-octomap-msgs \
        libprotobuf-dev protobuf-compiler libboost-all-dev \
        python-catkin-tools python3-catkin-pkg-modules python3-empy python3-rospkg-modules \
        python3-yaml python3-numpy python3-protobuf python3-pip python3-setuptools \
        iproute2 iputils-ping sudo procps build-essential \
    && rm -rf /var/lib/apt/lists/*

RUN python3 -m pip install --no-cache-dir pyquaternion==0.9.9 \
    && python3 -m pip install --no-cache-dir --ignore-installed "PyYAML==5.4.1"  # yaml.FullLoader needs PyYAML>=5.1 (bionic ships 3.12)

COPY . /ws/src/ros-net-sim
WORKDIR /ws

# Build as in the README (catkin build with python3)
RUN . /opt/ros/melodic/setup.sh \
    && catkin init \
    && catkin config --cmake-args -DPYTHON_EXECUTABLE=/usr/bin/python3 -DCMAKE_BUILD_TYPE=Release \
    && catkin build -j8 --no-status --summarize

RUN chmod +x /ws/src/ros-net-sim/docker/*.sh /ws/src/ros-net-sim/docker/*.py
CMD ["/ws/src/ros-net-sim/docker/run_demo.sh", "all"]
