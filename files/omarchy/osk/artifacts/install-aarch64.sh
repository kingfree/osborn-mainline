#!/bin/bash
# Install omarchy-osk (aarch64 port) as an independent program in /opt/omarchy-osk.
# Run as root from the unpacked port tree (the directory containing bin/ and data/),
# or from anywhere with the tree unpacked at /opt/omarchy-osk.
# Does not touch wvkbd, fcitx5, Hyprland or any autostart configuration.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${OSK_DEST:-/opt/omarchy-osk}"
PREFIX="${OSK_BIN:-/usr/local/bin}"
OSBORN_HOME=/home/osborn

if [[ $(uname -m) != aarch64 ]]; then echo "install-aarch64.sh: needs aarch64 (this is $(uname -m))" >&2; exit 1; fi

mkdir -p "$DEST/bin" "$DEST/data"
if [[ $(cd "$DEST" && pwd) != "$SRC" ]]; then
  install -m 755 "$SRC/bin/omarchy-oskd" "$DEST/bin/omarchy-oskd"
  install -m 755 "$SRC/bin/omarchy-osk" "$DEST/bin/omarchy-osk"
  install -m 755 "$SRC/bin/omarchy-osk-autoshow" "$DEST/bin/omarchy-osk-autoshow"
  install -m 755 "$SRC/bin/omarchy-osk-toggle" "$DEST/bin/omarchy-osk-toggle"
  install -m 755 "$SRC/bin/omarchy-osk-restart" "$DEST/bin/omarchy-osk-restart"
  cp -a "$SRC/data/." "$DEST/data/"
fi

for b in omarchy-oskd omarchy-osk omarchy-osk-autoshow omarchy-osk-toggle omarchy-osk-restart; do
  ln -sfn "$DEST/bin/$b" "$PREFIX/$b"
done

# config: only create it if missing, so edits survive reinstalls
if [[ -d $OSBORN_HOME ]]; then
  install -d -o osborn -g osborn "$OSBORN_HOME/.config/omarchy-osk"
  if [[ ! -e $OSBORN_HOME/.config/omarchy-osk/config ]]; then
    install -o osborn -g osborn -m 644 "$SRC/port/config.example" "$OSBORN_HOME/.config/omarchy-osk/config"
    echo "wrote $OSBORN_HOME/.config/omarchy-osk/config"
  fi
fi

# optional user unit for the auto-show daemon; installed but NOT enabled
if [[ -f $SRC/port/omarchy-osk-autoshow.service ]]; then
  install -D -m 644 "$SRC/port/omarchy-osk-autoshow.service" /etc/systemd/user/omarchy-osk-autoshow.service
fi
echo "installed omarchy-osk to $DEST; commands linked in $PREFIX"
