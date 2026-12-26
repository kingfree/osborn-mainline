# Research: Bluetooth on Smartisan Nut Pro 2 "osborn" (WCN3990, SDM660) — mainline 7.4.0-sdm660 + Arch Linux ARM + OmaMobile/Omarchy

Date: 2026-12-26. Read-only online research; no phone changes were made.

## TL;DR

The controller side is already working (hci0, firmware crbtfw21.tlv/crnv21.bin downloaded, RF-kill unblocked).
What is missing is the userspace side Omarchy / OmaMobile assume, which never got installed/enabled on this phone:

1. `bluetooth.service` (bluetoothd, BlueZ 5.88) is **disabled and not running**. PipeWire's
   `spa.bluez5: BlueZ system service is not available` is a direct consequence.
2. `bluez-utils` (provides `bluetoothctl`, `btmgmt`) is **not installed**. OmaMobile's own Bluetooth code
   needs `bluetoothctl`:
   - `/usr/bin/omarchy-bluetooth-power` (called by the QuickSettings Bluetooth tile/panel) uses
     `bluetoothctl list/show/power on` and `rfkill block|unblock bluetooth`.
   - `omamobile-bt-agent` (the panel's pairing helper) shells out to
     `systemd-run --user --on-active=120 bluetoothctl unblock <address>` after a disconnect.
     Without `bluetoothctl` that timer silently fails and the device stays `Blocked` indefinitely.
3. `bluez-tools` (`bt-agent`) is part of Omarchy's base package list and its `bt-agent.service` is enabled at
   Omarchy first-run. On OmaMobile it is deliberately held off by a drop-in condition, so it being inactive
   is **expected** — do NOT create `~/.config/omamobile/bt-agent`.
4. No `/etc/bluetooth/main.conf` changes are needed (stock `AutoEnable=true` default powers the adapter on
   when bluetoothd starts; Omarchy deliberately leaves AutoEnable at stock). No OmaMobile repo config under
   `/etc/bluetooth` exists for any device.

## Actionable steps (on the phone, as root / osborn)

```sh
# 1. Packages (ALARM aarch64 extra, all 5.88-1 / 0.2.0-6 as of 2026-12-26; matches installed bluez 5.88-1)
sudo pacman -S --needed bluez bluez-libs bluez-utils bluez-tools
#   bluez-utils 5.88-1  -> /usr/bin/bluetoothctl, /usr/bin/btmgmt, /usr/bin/btmon, bluetooth-player, ...
#   bluez-tools 0.2.0-6 -> /usr/bin/bt-agent, bt-adapter, bt-device, bt-network, bt-obex
#   (if the mirror has moved past 5.88, upgrade bluez/bluez-libs together with bluez-utils: pacman -Syu)

# 2. Enable + start bluetoothd (this is what Omarchy's install/hardware/bluetooth.sh and
#    OmaMobile firstboot s_services() would have done: systemctl enable bluetooth.service)
sudo systemctl enable --now bluetooth.service
systemctl status bluetooth.service --no-pager

# 3. Radio unblocked (already is) and adapter powered
rfkill list bluetooth              # expect: Soft blocked: no, Hard blocked: no
bluetoothctl list                  # expect: Controller XX:XX:XX:XX:XX:XX hci0 [default]
bluetoothctl show                  # expect: Powered: yes  (BlueZ >= 5.65 AutoEnable=true default)
#   if Powered: no -> sudo bluetoothctl power on   (or: omarchy-bluetooth-power on)
#   if Soft blocked: yes -> sudo rfkill unblock bluetooth

# 4. Restart WirePlumber so the bluez5 SPA monitor re-probes D-Bus
systemctl --user restart wireplumber.service
journalctl --user -u wireplumber -b --no-pager | grep -i bluez   # expect no "BlueZ system service is not available"
journalctl -u bluetooth -b --no-pager | grep -iE "Endpoint registered|A2DP|Controller" 
#   expect bluetoothd "Endpoint registered: sender=:1.xx path=/MediaEndpoint/A2DPSink" and ".../A2DPSource"

# 5. Verify the OmaMobile/Omarchy side
systemctl --user status bt-agent.service --no-pager   # EXPECTED: inactive (dead), ConditionPathExists=... not met (NOT a fault)
systemctl --user show bt-agent.service -p DropInPaths -p ConditionResult --value
ls -l /usr/share/omamobile/shell/bin/omamobile-bt-agent /usr/bin/omarchy-bluetooth-power
omarchy-shell shell call omamobile.quicksettings state ''           # bluetooth: true in JSON
omarchy-shell shell call omamobile.quicksettings bluetoothPanel ''  # snapshot: enabled/available, helper state
omarchy-shell shell call omamobile.quicksettings openBluetooth ''  # opens panel (also returns snapshot)
```

Do **not** run `touch ~/.config/omamobile/bt-agent`: that opts into Omarchy's `bt-agent -c NoInputNoOutput`
auto-accept agent and disables the phone panel's own confirmation sheets. Leaving it absent makes
`bt-agent.service` skip via `/usr/lib/systemd/user/bt-agent.service.d/omamobile.conf`
(`ConditionPathExists=%h/.config/omamobile/bt-agent`).

### A2DP / Bluetooth audio (PipeWire + WirePlumber)

Once bluetoothd runs, PipeWire/WirePlumber need no Bluetooth daemon beyond their bluez5 SPA plugin (already
present: the log line came from `spa.bluez5`; Arch `pipewire-audio`). Recommended extras:

- Omarchy's A2DP auto-connect drop-in (copy to user config if not already there):
  `~/.config/wireplumber/wireplumber.conf.d/bluetooth-a2dp-autoconnect.conf`:
  ```
  monitor.bluez.rules = [
    {
      matches = [ { device.name = "~bluez_card.*" } ]
      actions = { update-props = { bluez5.auto-connect = [ a2dp_sink a2dp_source ] } }
    }
  ]
  ```
  (source: omacom/omarchy v4.5.0 `config/wireplumber/wireplumber.conf.d/bluetooth-a2dp-autoconnect.conf`;
  master's `install/hardware/bluetooth.sh` copies it into `~/.config/wireplumber/wireplumber.conf.d/`;
  v4.5.0's bluetooth.sh only enables the service, so create the file by hand if missing.)
- If an A2DP headset/earbuds connect then immediately drop with bluetoothd logging
  `socket(STREAM, RFCOMM): Protocol not supported` (kernel without `CONFIG_BT_RFCOMM`) use the A2DP-only
  WirePlumber roles from OmaMobile issue #1424:
  `~/.config/wireplumber/wireplumber.conf.d/51-bluez-a2dp-only.conf`:
  ```
  monitor.bluez.properties = {
    bluez5.roles = [ a2dp_sink a2dp_source ]
  }
  ```
  Check the kernel first: sdm660-mainline `arch/arm64/configs/sdm660_defconfig` (branch sdm660-7.4.0) has
  `CONFIG_BT_RFCOMM=m`, `CONFIG_BT_RFCOMM_TTY=y`; verify on phone with `modinfo rfcomm` / `zgrep BT_RFCOMM /proc/config.gz`.
  With RFCOMM present, HFP/HSP profile sockets work, but OmaMobile notes WirePlumber's
  autoswitch-to-headset-profile can pull music to call quality when recording — optional
  `bluez5.autoswitch-to-headset-profile = false` if that bites.
- Note (Arch wiki): WirePlumber's bluez logind "seat monitoring" unblocks Bluetooth on login and blocks on
  logout, which can override the rfkill-persisted "off" state at next login. If the phone turns BT back on after
  reboot/login when the user turned it off, add
  `~/.config/wireplumber/wireplumber.conf.d/disable-logind.conf` with
  `wireplumber.profiles = { main = { monitor.bluez.seat-monitoring = disabled } }`.
  Not needed for basic operation.
- Verify audio: pair/connect from the QuickSettings Bluetooth panel (or `bluetoothctl` pair/trust/connect), then
  `wpctl status` should list a `bluez_card.XX_XX_...` with `a2dp-sink` profile; `pactl list cards short`.

### Controller address (only if needed)

`bluetoothctl show` should print the real MAC (WCN3990 reads bdaddr from NVM `qca/crnv21.bin` via btqca).
If it shows `00:00:00:00:00:00` or a placeholder, set the real one at runtime while powered off (pattern from
OmaMobile's `omamobile-bt-addr`, written for Broadcom but the btmgmt sequence is generic):
```sh
sudo btmgmt --index 0 power on   # only if never powered yet
sudo btmgmt --index 0 power off
sudo btmgmt --index 0 public-addr XX:XX:XX:XX:XX:XX
sudo btmgmt --index 0 power on
```
Persistent options: DT `local-bd-address` (or `qcom,local-bd-address-broken` if the firmware rejects it), or a
udev+systemd unit like `omamobile-device-*/vendor/udev/rules.d/80-omamobile-bt-addr.rules` +
`omamobile-bt-addr@.service`. Not in scope for a vanilla WCN3990 NVM.

## 1. OmaMobile (github.com/omamobile/omamobile, branch main) — Bluetooth design

### Packages / firstboot
- `packages/omamobile-shell/PKGBUILD`: `depends=(omarchy omamobile-apps 'omamobile-omarchy>=0.1.11' 'omamobile-owl-widgets>=0.1.2' bash squeekboard bluez wf-recorder python python-dbus python-gobject ... pipewire-audio pipewire-pulse pipewire-alsa wireplumber inotify-tools qt6-declarative iproute2 jq dnsmasq foot xdg-terminal-exec xdg-desktop-portal-gnome)`. Note it lists **`bluez` only**, not `bluez-utils`/`bluez-tools` — it relies on Omarchy's base package list (`bluez bluez-tools bluez-utils`) and the root image.
- `packages/omamobile-firstboot/bin/omamobile-firstboot` `s_services()`: enables
  `NetworkManager.service systemd-networkd.service systemd-resolved.service sshd.service sddm.service bluetooth.service systemd-timesyncd.service ufw.service` via `systemctl enable`. So a fully-installed phone is expected to have `bluetooth.service` enabled; this one doesn't, i.e. that step never ran (cf. omamobile `device/cheetah/BLUETOOTH-PLAN.md` §5: "Check both on the phone (pacman -Q bluez, systemctl is-enabled bluetooth): the per-user install never fully ran there.").
- `packages/omamobile-shell/install` lines 38-40:
  ```
  # Omarchy's auto-accepting Bluetooth agent stays off on the phone (opt-in);
  # the Bluetooth panel's own agent asks the owner instead.
  install -Dm644 systemd/user/bt-agent-omamobile.conf "$destination/usr/lib/systemd/user/bt-agent.service.d/omamobile.conf"
  ```
- `packages/omamobile-shell/systemd/user/bt-agent-omamobile.conf`: comment + `[Unit] ConditionPathExists=%h/.config/omamobile/bt-agent`. "To run it anyway: touch ~/.config/omamobile/bt-agent".
- `packages/omamobile-shell/bin/omamobile-setup-user` lines 622-640: at every login, if `/usr/lib/systemd/user/bt-agent.service` exists and `~/.config/omamobile/bt-agent` does not, it reloads the user manager if the drop-in wasn't read yet and stops a still-running `bt-agent.service`. It never changes the unit's enabled state.

### QuickSettings Bluetooth tile / panel (packages/omamobile-shell/plugins/omamobile.quicksettings)
- `QuickSettings.qml`:
  - Backend note (l.44): "Backends are the same ones Omarchy's desktop panels drive: Quickshell's NetworkManager and BlueZ services, `omarchy-bluetooth-power`, PipeWire, ...".
  - `bluetooth.adapter = Bluetooth.defaultAdapter` (Quickshell.Bluetooth over org.bluez D-Bus), `available = !!adapter`, `enabled = adapter.enabled`. No adapter in Properties -> tile dims / "No adapter".
  - `toggle()`: `Quickshell.execDetached(["omarchy-bluetooth-power", enabled ? "off" : "on"])` (rfkill block/unblock persists across reboots; BlueZ Powered does not).
  - IPC: `omarchy-shell shell call omamobile.quicksettings state ''`, `openBluetooth ''`, `bluetoothPanel ''`.
- `BluetoothPanel.qml`:
  - "Quickshell.Bluetooth (BlueZ over D-Bus) is the device list, power state, visibility, disconnect, forget and rename. It has no pairing agent and no RSSI or device class, so while the panel is open it runs `omamobile-bt-agent`: a small BlueZ agent that answers numeric comparison, passkey and PIN requests through this panel's sheets, holds the discovery session, reports RSSI/appearance/class, and pairs and connects so failures come back with BlueZ's reason. Without the helper the panel still lists, pairs (Just Works only) and connects through Quickshell."
  - Runs `["omamobile-bt-agent", "--pairable-window", "<visibleSeconds=120>"]` when the adapter wasn't already pairable, else `["omamobile-bt-agent"]`; talks JSON lines over stdin/stdout; helper sets Pairable/PairableTimeout/DiscoverableTimeout, power-saves.
  - The panel implements no adapter power-on itself: its switch signal `powerToggleRequested` is wired in QuickSettings.qml `onPowerToggleRequested: bluetooth.toggle()` -> `omarchy-bluetooth-power`.
- `bin/omamobile-bt-agent` (Python, python-dbus + python-gobject, installed to /usr/share/omamobile/shell/bin): D-Bus `org.bluez` agent at `/org/omamobile/bluetooth/agent`; on `disconnect` sets `Blocked=True` then runs
  `subprocess.run([systemd-run, "--user", "--quiet", "--collect", "--on-active=120", "bluetoothctl", "unblock", address], check=False)` — i.e. it requires `bluetoothctl` on PATH for the 2-minute unblock timer (env override `OMAMOBILE_BT_SYSTEMD_RUN` for tests only).
- `docs/TOUCH-PLAN.md`: mentions the Bluetooth panel only for layout (rescales above OSK; "not yet rendered on their side" at the time of that plan).
- No osborn / sdm660 / WCN3990 files or issues in omamobile/omamobile (tree grep + GitHub search "osborn" -> 0; "sdm660" -> #707 lavender port, #1421/#1422 Zenfone 5).
- `device/cheetah/BLUETOOTH-PLAN.md` §5 "What Omarchy's Bluetooth UI needs": bluez, bluez-utils, bluez-tools in `omarchy-base.packages`; `install/hardware/bluetooth.sh` enables `bluetooth.service`; power state kept in rfkill soft block (`rfkill` + `systemd-rfkill`); PipeWire/WirePlumber handle A2DP/HFP once BlueZ is up.

### OmaMobile Omarchy patches
- `packages/omamobile-omarchy/patches/0035-bluetooth-a-disconnected-device-stays-disconnected.patch` (against Omarchy 4.5.0): patches `bin/omarchy-bluetooth-device` to `bluetoothctl block` on disconnect, `unblock` on pair/connect, and schedule `systemd-run --user --quiet --collect --on-active=120 bluetoothctl unblock "$address"` after disconnect. Again: needs `bluetoothctl` (bluez-utils). It does not touch `omarchy-bluetooth-power`, `bt-agent.service` or `/etc/bluetooth/main.conf`.
- `packages/omamobile-omarchy/PKGBUILD`: `depends=('omarchy>=4.0.6' ...)`; patches applied after every Omarchy upgrade.

## 2. Omarchy (omacom/omarchy; formerly basecamp/omarchy) v4.5.0 — Bluetooth setup

- `install/omarchy-base.packages`: contains `bluez`, `bluez-tools`, `bluez-utils` (plus `wireplumber`, `quickshell`).
- `install/hardware/bluetooth.sh` (v4.5.0): `systemctl enable bluetooth.service`; on image first boot `systemctl start --no-block bluetooth.service`; "AutoEnable stays at its stock default on purpose... `omarchy-bluetooth-power` holds the state in the rfkill soft block instead".
- `install/user/first-run/enable-user-units.sh`: `systemctl --user enable --now` for `bt-agent.service` (plus owed, omarchy-recover-internal-monitor, omarchy-sleep-lock, omarchy-migrate-notify, omarchy-fcitx5, omarchy-crash-watch), with ConditionPath* keeping units inert where they don't apply.
- `default/systemd/user/bt-agent.service`:
  ```
  [Unit]
  Description=Bluetooth pairing agent (auto-accept)
  ConditionPathIsDirectory=/sys/class/bluetooth
  After=dbus.socket
  Requires=dbus.socket
  [Service]
  Type=simple
  ExecCondition=/usr/bin/systemctl is-active --quiet bluetooth.service
  ExecStart=/usr/bin/bt-agent -c NoInputNoOutput
  Restart=on-failure
  RestartSec=2
  [Install]
  WantedBy=graphical-session.target
  ```
  (`/usr/bin/bt-agent` comes from `bluez-tools`; `bluez-tools` also ships bt-adapter, bt-device, bt-network, bt-obex.)
- `bin/omarchy-bluetooth-power <on|off|toggle|is-on>`: `on` -> `rfkill unblock bluetooth`, waits up to 2 s for any controller to report `Powered: yes`, else `timeout 5s bluetoothctl power on`; `off` -> `rfkill block bluetooth`; `toggle`/`is-on` via `bluetoothctl list` + `bluetoothctl show`. Needs `bluetoothctl` and `rfkill`.
- `bin/omarchy-bluetooth-device <pair|connect|disconnect|forget> <addr>`: `bluetoothctl show/pair/trust/connect/disconnect/remove`; `power_on()` calls `omarchy-bluetooth-power on`.
- `bin/omarchy-restart-bluetooth`: `rfkill unblock bluetooth; rfkill list bluetooth` (and echo "Unblocking bluetooth..."). Current master also has `bin/omarchy-launch-bluetooth` (`rfkill unblock bluetooth; exec omarchy-launch-or-focus-tui bluetui`) -> upstream master now uses bluetui (ALARM has bluetui 0.8.3-1, optional); OmaMobile replaces that TUI with its own BluetoothPanel, so bluetui is not needed.
- `config/wireplumber/wireplumber.conf.d/bluetooth-a2dp-autoconnect.conf` in v4.5.0 (master `default/wireplumber/...`): content given above.
- Note: Arch/Omarchy `/etc/bluetooth/main.conf` is stock; BlueZ >= 5.65 default `AutoEnable=true` (Arch wiki "Default adapter power state"), which is why starting bluetooth.service with rfkill unblocked should leave hci0 `Powered: yes` without any config file. Omarchy docs do not set `[Policy] AutoEnable=false` anymore (the v4.5.0 bluetooth.sh comment says it was tried and removed).
- Omarchy's predecessor documentation (basecamp/omarchy GitHub repo moved to omacom/omarchy; v4.5.0 is the version OmaMobile's 0035 patch and the phone's patch set are against).

## 3. Arch Linux / Arch Linux ARM package facts (queried 2026-12-26)

ALARM aarch64 "extra" (archlinuxarm.org/packages/aarch64/<name>):
- `bluez 5.88-1` — Daemons for the bluetooth protocol stack (split base; installed on phone).
- `bluez-libs 5.88-1` — Deprecated libraries for the bluetooth protocol stack (installed on phone).
- `bluez-utils 5.88-1` — "Development and debugging utilities for the bluetooth protocol stack"; base pkg bluez; provides/replaces `bluez-plugins`; deps dbus glib2 glibc readline systemd-libs; optdeps ell, perl. **Not installed on phone.** Contains `/usr/bin/bluetoothctl`, `/usr/bin/btmgmt`, `/usr/bin/btmon`, `/usr/bin/bluetooth-player`, `btgatt-client/server`, `btproxy`, `btattach`, `btinfo`, `btconfig`, etc.
- `bluez-tools 0.2.0-6` — "A set of tools to manage Bluetooth devices for Linux" (khvzak/bluez-tools). Contains `/usr/bin/bt-agent`, `bt-adapter`, `bt-device`, `bt-network`, `bt-obex`. **Not installed on phone.** Needed only if the user opts into Omarchy's auto-accept agent; otherwise optional but harmless and matches Omarchy base.
- `bluez-deprecated-tools 5.88-1` — old hcitool/hciconfig etc.; not needed.
- `bluez-obex 5.88-1`, `bluetui 0.8.3-1`, `blueman 2.4.6-2` — optional; not needed for the OmaMobile panel.

Arch x86_64 extra (same 5.88-1, same split; archlinux.org/packages/extra/x86_64/<name>/files/json/):
- bluez-utils file list includes usr/bin/bluetoothctl, usr/bin/btmgmt, usr/bin/btmon, usr/bin/bluetooth-player, ...
- bluez-tools file list: usr/bin/bt-adapter, usr/bin/bt-agent, usr/bin/bt-device, usr/bin/bt-network, usr/bin/bt-obex.
- bluez-utils and bluez-tools are in the official Arch `extra` repo, so ALARM rebuilds them in its aarch64 `extra`; both present and current on ALARM as of the query.
- No bluez package exists inside omamobile/omamobile; it consumes Omarchy/Arch packages.

## 4. WCN3990 / SDM660 mainline notes

- Driver/firmware naming (sdm660-mainline/linux branch `sdm660-7.4.0`, drivers/bluetooth/btqca.c): for `QCA_WCN3990` rampatch name = `qca/crbtfw%02x.tlv` with `rom_ver`; NVM = `qca/crnv%02x%s.bin` (suffix "u" only when soc_id == WCN3991). The phone's ROM 0x201 -> `qca/crbtfw21.tlv` + `qca/crnv21.bin` (dmesg already shows both downloaded and "QCA setup on UART is completed", "AOSP extensions version v0.96"). **Do not switch to crbtfw31.tlv** — that is for WCN3991-class ROMs; current logs prove the correct pair is loading. (Firmware already installed; no firmware action needed.)
- `drivers/bluetooth/hci_qca.c` (same branch): WCN3990 uses 4 regulators vddio/vddxo/vddrf/vddch0, a single-byte power-on pulse sent at 115200 bps (BC) after disabling flow control, then baud switch; DT props: `max-speed` (typical SDM660 mainline: `max-speed = <3200000>` on `&blsp2_uart1`'s `bluetooth` child, `compatible = "qcom,wcn3990-bt"`, as in `sdm660-xiaomi-lavender-common.dtsi`), optional `firmware-name`, optional `qcom,local-bd-address-broken`; bdaddr set via `hdev->set_bdaddr = qca_set_bdaddr`. Comment in qca_power_on(): "wcn3990 supports RF COEX antenna for both Wi-Fi/BT and also we use the same power inputs to turn on and off for Wi-Fi/BT. Powering up the power sources will not enable BT, until we send a power on pulse at 115200 bps." => BT/Wi-Fi coex is handled in firmware/shared rails; no host-side coex config found or needed. Since dmesg shows setup complete, none of the DT/serdev/baudrate details need touching.
- SDM660 kernel defconfig (sdm660-mainline/linux `arch/arm64/configs/sdm660_defconfig`): `CONFIG_BT=m`, `CONFIG_BT_RFCOMM=m`, `CONFIG_BT_RFCOMM_TTY=y`, `CONFIG_BT_BNEP=m`, `CONFIG_BT_HIDP=m`, `CONFIG_BT_AOSPEXT=y`, `CONFIG_BT_HCIUART=m`, `CONFIG_BT_HCIUART_QCA=y`, `CONFIG_RFKILL=m`. So HFP/RFCOMM should be available (unlike the shared OmaMobile fragment in issue #1424); confirm on the phone (`modinfo rfcomm`).
- Known 7.4-rc regression: sdm660-mainline/linux issue #283 "WCN3990 Bluetooth is broken on 7.4-rcX kernels" (minlexx, 2026-12-18, open): symptoms `QCA Failed to send TLV segment (-110)`, `Failed to request file: qca/crbtfw21.tlv (-110)`, retries, `Reading QCA version information failed (-110)`, `Opcode 0x0c03 failed: -110`, `QCA Change address cmd failed (-110)`; reporter suspects commit 45e28b01e4d0 ("hci_qca reopen/close rework"). Our 7.4.0-sdm660 already downloads firmware fine, so not affected now — but if a future kernel update reintroduces TLV -110, it is a kernel regression, not a BlueZ/userspace problem.
- IPv6/BlueZ 5.88: no WCN3990-specific BlueZ 5.88 bug found in searches (GitHub issue search "wcn3990 bluetooth", "sdm660 bluetooth bluez"). The only phone-side BlueZ-related OmaMobile issue is the RFCOMM kernel config one (#1424 / PR #1439) and HFP/call-audio limits (e.g. atoll-os issue #20 for a different SoC).
- No osborn/Smartisan DTS in sdm660-mainline linux `arch/arm64/boot/dts/qcom` listing at the time of research (port likely carries its own DTS outside that dir / not upstreamed); nothing Bluetooth-specific for osborn is documented in the repos searched.

## 5. Expected state after the fix (verification checklist)

- `systemctl is-enabled bluetooth.service` -> `enabled`; `systemctl is-active bluetooth.service` -> `active`.
- `rfkill list bluetooth` -> Soft blocked: no, Hard blocked: no.
- `bluetoothctl list` -> `Controller <MAC> hci0 [default]`; `bluetoothctl show` -> `Powered: yes` (AutoEnable default), `Discoverable: no`, `Pairable: no`.
- `journalctl -u bluetooth -b` -> `Controller <MAC> hci0` ... `Endpoint registered: sender=:1.xx path=/MediaEndpoint/A2DPSink` and `/MediaEndpoint/A2DPSource` (from WirePlumber/PipeWire), no "BlueZ system service is not available" in user wireplumber log.
- `omarchy-shell shell call omamobile.quicksettings state ''` -> bluetooth true/available; opening the panel spawns `omamobile-bt-agent` and returns `helper: "ready"` in the snapshot; pairing shows the phone's own confirmation sheet (numeric comparison/passkey/PIN).
- `systemctl --user status bt-agent.service` -> inactive (dead) due to the OmaMobile drop-in condition; not failed. `~/.config/omamobile/bt-agent` absent.
- Toggle in panel off/on: `rfkill list bluetooth` toggles Soft blocked yes/no and adapter follows.
- Audio: after pairing headphones, `wpctl status` shows `bluez_card.*` with a2dp-sink; playback works.

## 6. Sources / evidence URLs

OmaMobile (github.com/omamobile/omamobile, branch main; raw.githubusercontent.com/omamobile/omamobile/main/...):
- packages/omamobile-shell/PKGBUILD (depends incl. bluez, python-dbus, python-gobject, pipewire-audio, wireplumber)
- packages/omamobile-shell/install (bt-agent.service.d/omamobile.conf install)
- packages/omamobile-shell/systemd/user/bt-agent-omamobile.conf (ConditionPathExists=%h/.config/omamobile/bt-agent)
- packages/omamobile-shell/bin/omamobile-setup-user (bt-agent hold-off, l.622-640)
- packages/omamobile-shell/bin/omamobile-bt-agent (BlueZ agent; bluetoothctl unblock timer)
- packages/omamobile-shell/plugins/omamobile.quicksettings/QuickSettings.qml (bluetooth object, toggle via omarchy-bluetooth-power, IPC)
- packages/omamobile-shell/plugins/omamobile.quicksettings/BluetoothPanel.qml, BluetoothModel.js
- packages/omamobile-firstboot/bin/omamobile-firstboot (s_services enables bluetooth.service)
- packages/omamobile-omarchy/patches/0035-bluetooth-a-disconnected-device-stays-disconnected.patch, packages/omamobile-omarchy/PKGBUILD
- device/cheetah/BLUETOOTH-PLAN.md (§5), packages/omamobile-device-cheetah/bin/omamobile-bt-addr + vendor udev rule/service (btmgmt public-addr pattern)
- Issues: https://github.com/omamobile/omamobile/issues/1424 (no RFCOMM in shared kernel config; A2DP-only WirePlumber roles workaround), PR https://github.com/omamobile/omamobile/pull/1439, issue https://github.com/omamobile/omamobile/issues/707 (lavender SDM660 port; BT listed as working by hand).
- Tree API used for grep: https://api.github.com/repos/omamobile/omamobile/git/trees/main?recursive=1

Omarchy (github.com/omacom/omarchy, tag v4.5.0; raw.githubusercontent.com/omacom/omarchy/v4.5.0/...):
- install/omarchy-base.packages (bluez, bluez-tools, bluez-utils)
- install/hardware/bluetooth.sh (systemctl enable bluetooth.service; AutoEnable stock)
- install/user/first-run/enable-user-units.sh (systemctl --user enable --now bt-agent.service)
- default/systemd/user/bt-agent.service (ExecStart=/usr/bin/bt-agent -c NoInputNoOutput)
- bin/omarchy-bluetooth-power, bin/omarchy-bluetooth-device, bin/omarchy-restart-bluetooth
- config/wireplumber/wireplumber.conf.d/bluetooth-a2dp-autoconnect.conf
- master: bin/omarchy-launch-bluetooth (bluetui), install/hardware/bluetooth.sh (copies A2DP autoconnect config)

Arch / ALARM:
- https://archlinuxarm.org/packages/aarch64/bluez-utils (5.88-1, aarch64, extra; base bluez; provides bluez-plugins)
- https://archlinuxarm.org/packages/aarch64/bluez-tools (0.2.0-6, aarch64, extra)
- https://archlinuxarm.org/packages/aarch64/bluez (5.88-1), .../bluez-libs, .../bluez-deprecated-tools, .../bluetui (0.8.3-1), .../blueman (2.4.6-2)
- https://archlinux.org/packages/extra/x86_64/bluez-utils/files/json/ and .../bluez-tools/files/json/ (file lists)
- https://wiki.archlinux.org/title/Bluetooth (Default adapter power state: BlueZ >=5.65 AutoEnable=true; logind note)
- https://wiki.archlinux.org/title/Bluetooth_headset (PipeWire only, restart bluetooth/wireplumber)
- https://wiki.archlinux.org/title/WirePlumber (monitor.bluez.seat-monitoring = disabled)

Kernel / WCN3990:
- https://github.com/sdm660-mainline/linux/tree/sdm660-7.4.0 (drivers/bluetooth/btqca.c, hci_qca.c, arch/arm64/configs/sdm660_defconfig, arch/arm64/boot/dts/qcom/sdm660-xiaomi-lavender-common.dtsi)
- https://github.com/sdm660-mainline/linux/issues/283 (WCN3990 Bluetooth broken on 7.4-rcX kernels; TLV -110)
- https://raw.githubusercontent.com/bluez/bluez/5.88/src/main.conf (#AutoEnable=true default)
