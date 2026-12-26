#!/bin/bash
# Install the osborn touch-feedback overlay + evdev reader (run as root on phone).
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
install -d -o osborn -g osborn /home/osborn/.local/share/osborn-touch
install -o osborn -g osborn -m 644 "$HERE/shell.qml" /home/osborn/.local/share/osborn-touch/shell.qml
install -m 755 "$HERE/../../bin/osborn-touchd" /usr/local/bin/osborn-touchd
install -o osborn -g osborn -m 644 "$HERE/../dotfiles/hypr-autostart.lua" /home/osborn/.config/hypr/autostart.lua
echo "installed; start now (as osborn):"
echo "  quickshell -n -p /home/osborn/.local/share/osborn-touch/shell.qml &"
