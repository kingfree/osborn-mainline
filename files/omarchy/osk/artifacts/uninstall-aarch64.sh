#!/bin/bash
# Remove the omarchy-osk aarch64 port. Keeps the user config unless --purge.
set -euo pipefail
DEST="${OSK_DEST:-/opt/omarchy-osk}"
PREFIX="${OSK_BIN:-/usr/local/bin}"
for b in omarchy-oskd omarchy-osk omarchy-osk-autoshow omarchy-osk-toggle omarchy-osk-restart; do
  [[ -L "$PREFIX/$b" && "$(readlink "$PREFIX/$b")" == "$DEST/bin/$b" ]] && rm -f "$PREFIX/$b"
done
rm -rf "$DEST" /etc/systemd/user/omarchy-osk-autoshow.service
if [[ ${1:-} == --purge ]]; then
  rm -rf /home/osborn/.config/omarchy-osk
  rm -f /home/osborn/.config/systemd/user/omarchy-osk-autoshow.service
fi
echo "removed omarchy-osk aarch64 port"
