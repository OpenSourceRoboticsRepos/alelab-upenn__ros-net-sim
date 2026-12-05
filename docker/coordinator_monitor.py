#!/usr/bin/env python3
"""Run the upstream NetworkCoordinator unchanged, plus a monitor thread that logs
synchronisation progress (time steps), intercepted packets and the node poses
carried in the physics coordinator's ChannelData. Replication helper, not upstream."""
import gzip
import sys
import threading
import time

import protobuf_msgs.channel_data_pb2 as cd
from network_coordinator import NetworkCoordinator


def monitor(nc, period):
    t0 = time.time()
    last_steps = 0
    while not nc.run_event.is_set():
        time.sleep(0.1)
        if time.time() - t0 > 60:
            return
    t0 = time.time()
    while nc.run_event.is_set():
        time.sleep(period)
        steps = nc.time_counter.value
        pkts = nc.packet_id.value
        poses = ""
        if nc.channel_data:
            try:
                c = cd.ChannelData()
                c.ParseFromString(gzip.decompress(bytes(nc.channel_data)))
                n = len(c.node_list) // 7
                poses = " ".join("n%d=(%.2f,%.2f,%.2f)" % (i + 1, *c.node_list[7 * i:7 * i + 3])
                                 for i in range(n))
                poses += " paths=%d" % len(c.path_details)
            except Exception as e:  # noqa
                poses = "channel_data parse error: %s" % e
        print("[monitor] t=%.1fs sync_steps=%d (+%d) packets_intercepted=%d %s"
              % (time.time() - t0, steps, steps - last_steps, pkts, poses), flush=True)
        last_steps = steps
    print("[monitor] FINAL sync_steps=%d packets_intercepted=%d wall=%.1fs"
          % (nc.time_counter.value, nc.packet_id.value, time.time() - t0), flush=True)


if __name__ == '__main__':
    nc = NetworkCoordinator(sys.argv[1])
    period = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
    threading.Thread(target=monitor, args=(nc, period), daemon=True).start()
    nc.run_network_coordinator()
    time.sleep(period + 0.5)
