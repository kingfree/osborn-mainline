#!/bin/sh
# /usr/local/sbin/netconsole-up.sh — netconsole over wlan0 -> host UDP 6666
# Requires a kernel built with CONFIG_NETCONSOLE=m + CONFIG_NETCONSOLE_DYNAMIC=y
# AND all loadable modules rebuilt with that same config (NET_POLL_CONTROLLER
# changes struct net_device_ops layout — old modules crash against a new kernel).
# Edit HOST_IP / HOST_MAC to your listener.
HOST_IP=192.168.0.10
HOST_MAC=38:05:25:32:30:a3
ip=""
for i in $(seq 1 40); do
  ip=$(ip -4 -o addr show wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)
  [ -n "$ip" ] && break
  sleep 1
done
[ -z "$ip" ] && { echo "netconsole-up: no wlan0 ip"; exit 1; }
echo "netconsole-up: local=$ip host=$HOST_IP"
modprobe netconsole netconsole="6666@$ip/wlan0,6666@$HOST_IP/$HOST_MAC"
