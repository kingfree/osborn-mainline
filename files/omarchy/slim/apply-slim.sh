#!/bin/bash
# Apply the omarchy desktop slimming patches (see README.md). Run as root.
set -e
cp -n /usr/share/omarchy/bin/omarchy-launch-shell /usr/share/omarchy/bin/omarchy-launch-shell.orig-osborn
python3 - <<'PY'
p='/usr/share/omarchy/bin/omarchy-launch-shell'
s=open(p).read()
old='QS_DISABLE_FILE_WATCHER=1 QS_NO_RELOAD_POPUP=1 \\\n'
if 'MALLOC_ARENA_MAX=2' not in s:
    assert old in s, "pattern not found"
    open(p,'w').write(s.replace(old,'QS_DISABLE_FILE_WATCHER=1 QS_NO_RELOAD_POPUP=1 MALLOC_ARENA_MAX=2 \\\n',1))
PY
f=/home/osborn/.config/omarchy/shell.json
cp -n "$f" "$f.bak-osborn"
python3 - <<'PY'
import json
p='/home/osborn/.config/omarchy/shell.json'
d=json.load(open(p))
drop={'omarchy.system-update','omarchy.agents'}
for k,v in (d.get('bar',{}).get('layout') or {}).items():
    if isinstance(v,list):
        d['bar']['layout'][k]=[x for x in v if not (isinstance(x,dict) and x.get('id') in drop)]
json.dump(d,open(p,'w'),indent=2,ensure_ascii=False)
PY
chown osborn:osborn "$f"
f=/home/osborn/.config/hypr/hyprland.lua
cp -n "$f" "$f.bak-osborn"
grep -q 'xwayland = { enabled = false }' "$f" || printf '\n-- osborn slim: no X11 apps on this phone, drop Xwayland (~36 MB)\nhl.config({ xwayland = { enabled = false } })\n' >> "$f"
chown osborn:osborn "$f"
f=/home/osborn/.config/xdg-desktop-portal/hyprland-portals.conf
cp -n "$f" "$f.bak" 2>/dev/null || true
sed -i 's/^org.freedesktop.impl.portal.FileChooser=gnome;gtk/org.freedesktop.impl.portal.FileChooser=gtk/' "$f"
chown osborn:osborn "$f" "$f.bak" 2>/dev/null || true
SIG=$(ls -t /run/user/1001/hypr/ 2>/dev/null | head -1)
R() { sudo -u osborn env HOME=/home/osborn XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus HYPRLAND_INSTANCE_SIGNATURE="$SIG" "$@"; }
R systemctl --user mask omarchy-crash-watch.service || true
R systemctl --user stop omarchy-crash-watch.service || true
echo "slim patches applied; reboot (or restart Hyprland/shell) to take effect"
