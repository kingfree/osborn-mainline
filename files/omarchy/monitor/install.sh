#!/bin/bash
# Install the osborn display-orientation additions onto an Omarchy 4.5 host.
# Backs up the stock files to /root/omarchy-monitor-orig (once) and copies the
# patched ones in place. Run as root on the phone; then restart the shell as
# the desktop user (omarchy-restart-shell) or reboot.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
BK=/root/omarchy-monitor-orig
mkdir -p "$BK"
for f in /usr/share/omarchy/shell/plugins/panels/monitor/Panel.qml /usr/bin/omarchy-monitor-state          /usr/share/omarchy/default/i18n/en/shell.json /usr/share/omarchy/default/i18n/zh-CN/shell.json; do
  [ -e "$BK/$(basename "$f")" ] || cp -a "$f" "$BK/"
done
install -m 644 "$HERE/Panel.qml" /usr/share/omarchy/shell/plugins/panels/monitor/Panel.qml
install -m 755 "$HERE/omarchy-monitor-state" /usr/bin/omarchy-monitor-state
install -m 644 "$HERE/shell-en.json" /usr/share/omarchy/default/i18n/en/shell.json
install -m 644 "$HERE/shell-zh.json" /usr/share/omarchy/default/i18n/zh-CN/shell.json
install -m 755 "$HERE/omarchy-hyprland-monitor-scaling" /usr/bin/omarchy-hyprland-monitor-scaling
install -m 755 "$HERE/../../bin/osborn-rotate" /usr/local/bin/osborn-rotate
echo "installed. restart the shell as osborn:"
echo "  runuser -u osborn -- env HOME=/home/osborn XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus omarchy-restart-shell"
