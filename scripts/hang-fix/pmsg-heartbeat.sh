#!/bin/sh
# /usr/local/sbin/pmsg-heartbeat.sh — heartbeat into ramoops pmsg (/dev/pmsg0).
# NOTE: on osborn, ramoops contents do not survive reboot (ABL/DDR init wipes RAM;
# verified with sysrq-trigger crash: /sys/fs/pstore stayed empty), so this is only
# useful for in-RAM/crashdump inspection, not as a reliable post-reboot log.
while :; do
    printf 'HB %s up=%s load=%s dirty_kB=%s\n' \
        "$(date +%s)" "$(cut -d. -f1 /proc/uptime)" \
        "$(cut -d' ' -f1-3 /proc/loadavg)" \
        "$(awk '/^Dirty:/{print $2}' /proc/meminfo)" > /dev/pmsg0 2>/dev/null
    sleep 5
done
