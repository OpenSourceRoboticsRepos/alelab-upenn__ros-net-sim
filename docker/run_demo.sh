#!/bin/bash
# Headless ROS-NetSim demo (replication helper). Usage: run_demo.sh [dummy|gazebo|all]
set -u
MODE=${1:-${DEMO:-all}}
PING_COUNT=${PING_COUNT:-10}
SYNC_SECONDS=${SYNC_SECONDS:-15}
WS=/ws
SRC=$WS/src/ros-net-sim
CFG=$SRC/example/cfg/example.yaml
LOG=/tmp/rosnetsim_logs; mkdir -p $LOG
source /opt/ros/melodic/setup.bash
source $WS/devel/setup.bash
export ROS_MASTER_URI=http://localhost:${ROS_MASTER_PORT:-11425}
# keep ROS / Gazebo transport on loopback so it is not routed through the TUN interfaces
export ROS_IP=127.0.0.1 GAZEBO_IP=127.0.0.1 IGN_IP=127.0.0.1  # IGN_IP: ign-transport multicast discovery (224.0.0.7) would otherwise go out on tun0/tun1
# network_coordinator.py is a plain module; make it importable for the example scripts
export PYTHONPATH=$SRC/network_coordinator/scripts:${PYTHONPATH}

fail=0
PIDS=()
cleanup() { for p in "${PIDS[@]:-}"; do kill $p 2>/dev/null; done; sleep 1; for p in "${PIDS[@]:-}"; do kill -9 $p 2>/dev/null; done; PIDS=(); rm -f /tmp/phy_server_socket /tmp/net_server_socket; }
trap cleanup EXIT

start_coordinator() {  # $1 = tag
  rm -f /tmp/nc_stdin; mkfifo /tmp/nc_stdin
  sleep 100000 > /tmp/nc_stdin &  PIDS+=($!)   # keep the coordinator's stdin open
  python3 -u $SRC/docker/coordinator_monitor.py $CFG 1.0 < /tmp/nc_stdin > $LOG/$1_coordinator.log 2>&1 &
  NC_PID=$!; PIDS+=($NC_PID)
}
stop_coordinator() {
  echo stop > /tmp/nc_stdin   # "Enter anything to stop"
  for i in $(seq 1 30); do kill -0 $NC_PID 2>/dev/null || break; sleep 0.5; done
}
wait_sync() {  # wait until sync steps are advancing
  for i in $(seq 1 120); do grep -q "sync_steps=[1-9]" $LOG/$1_coordinator.log 2>/dev/null && return 0; sleep 1; done; return 1
}
ping_test() {  # $1 = tag
  ping -I 192.168.0.1 -c $PING_COUNT -W 5 192.168.0.2 > $LOG/$1_ping.log 2>&1
  cat $LOG/$1_ping.log
  RX=$(sed -n 's/.* \([0-9]*\) received.*/\1/p' $LOG/$1_ping.log)
  AVG=$(sed -n 's#rtt [^=]*= [0-9.]*/\([0-9.]*\)/.*#\1#p' $LOG/$1_ping.log)
  echo "[demo] $1: ping received ${RX:-0}/$PING_COUNT, avg RTT ${AVG:-n/a} ms"
}

run_dummy() {
  echo "================ [demo] scenario 1: README dummy simulators ================"
  python3 -u $SRC/example/scripts/net_sim_dummy.py $CFG > $LOG/dummy_net.log 2>&1 & PIDS+=($!)
  python3 -u $SRC/example/scripts/phy_sim_dummy.py $CFG > $LOG/dummy_phy.log 2>&1 & PIDS+=($!)
  start_coordinator dummy
  if ! wait_sync dummy; then echo "[demo] dummy: synchronisation never started"; cat $LOG/dummy_*.log; fail=1; cleanup; return; fi
  ip -brief addr show | grep tun
  ping_test dummy
  sleep 3
  stop_coordinator
  cleanup
  echo "--- coordinator monitor (last lines) ---"; grep monitor $LOG/dummy_coordinator.log | tail -5
  echo "--- phy_sim_dummy (first ChannelData print) ---"; head -30 $LOG/dummy_phy.log
  echo "--- net_sim_dummy ---"; grep -c "Packet captured" $LOG/dummy_net.log | sed 's/^/packets captured+delayed by net_sim_dummy: /'
  if [ "${RX:-0}" -ge $((PING_COUNT/2)) ] && awk "BEGIN{exit !(${AVG:-0} >= 900 && ${AVG:-0} <= 1500)}"; then
    echo "[demo] dummy: PASS (RTT ~1000 ms = 2 x 500 ms hold by the dummy network simulator)"
  else echo "[demo] dummy: FAIL"; fail=1; fi
}

run_gazebo() {
  echo "================ [demo] scenario 2: Gazebo physics coordinator (gzserver, headless) ================"
  roscore -p ${ROS_MASTER_PORT:-11425} > $LOG/roscore.log 2>&1 & PIDS+=($!)
  for i in $(seq 1 30); do rosparam list >/dev/null 2>&1 && break; sleep 1; done
  rosparam load $CFG
  rosparam set /use_sim_time true
  stdbuf -oL -eL $WS/devel/lib/physics_coordinator/gazebo_custom_server -e ode $SRC/docker/demo.world _simulation_step_time_ms:=10 \
      > $LOG/gazebo.log 2>&1 & PIDS+=($!)
  python3 -u $SRC/example/scripts/net_sim_dummy.py $CFG > $LOG/gazebo_net.log 2>&1 & PIDS+=($!)
  start_coordinator gazebo
  if ! wait_sync gazebo; then echo "[demo] gazebo: synchronisation never started"; tail -n 30 $LOG/gazebo.log $LOG/gazebo_coordinator.log; fail=1; cleanup; return; fi
  sleep $SYNC_SECONDS
  ping_test gazebo
  # freeze the coordinator (=> Gazebo is blocked waiting for the next sync step), read Gazebo's clock
  kill -STOP $NC_PID; sleep 1
  C1=$(timeout 10 rosservice call /gazebo/get_world_properties 2>/dev/null | sed -n 's/^sim_time: *//p')
  kill -CONT $NC_PID
  stop_coordinator
  S1=$(sed -n 's/.*FINAL sync_steps=\([0-9]*\).*/\1/p' $LOG/gazebo_coordinator.log)
  echo "--- gazebo (physics coordinator) ---"; grep gazebo_custom_main $LOG/gazebo.log | head -12; grep -c "Packet captured" $LOG/gazebo_net.log | sed 's/^/packets captured+delayed by net_sim_dummy: /'
  echo "--- coordinator monitor ---"; grep monitor $LOG/gazebo_coordinator.log | sed -n '1,6p;$p'
  cleanup
  echo "[demo] gazebo: sync steps=$S1 -> expected Gazebo time $(awk "BEGIN{print ${S1:-0}*0.010}") s; Gazebo sim_time (get_world_properties)=${C1:-n/a} s"
  Z2=$(grep monitor $LOG/gazebo_coordinator.log | grep -o 'n2=([^)]*)' | tail -1)
  echo "[demo] gazebo: agent2 final pose $Z2 (dropped from z=3.00)"
  SYNC_OK=$(awk "BEGIN{d=${C1:-0}-${S1:-0}*0.010; if (d<0) d=-d; print (${S1:-0}>50 && d<0.5)?1:0}")
  if [ "$SYNC_OK" = 1 ] && [ "${RX:-0}" -ge $((PING_COUNT/2)) ]; then echo "[demo] gazebo: PASS (Gazebo clock == sync steps x 10 ms, ping delivered)"; else echo "[demo] gazebo: FAIL"; fail=1; fi
}

case $MODE in
  dummy) run_dummy ;;
  gazebo) run_gazebo ;;
  all) run_dummy; run_gazebo ;;
esac
[ $fail -eq 0 ] && echo "[demo] RESULT: PASS" || echo "[demo] RESULT: FAIL"
exit $fail
