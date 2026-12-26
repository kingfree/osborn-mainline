# Hang diagnostics / P0 hardening files (osborn)

Installed on the phone 2026-12-27; see `docs/10-stability-pitfalls.md` and
`research/kernel-hang-fix-results.md`.

| file | install path |
| --- | --- |
| `90-hang.conf` | `/etc/sysctl.d/90-hang.conf` |
| `80-io.conf` | `/etc/sysctl.d/80-io.conf` |
| `10-sync.conf` | `/etc/systemd/journald.conf.d/10-sync.conf` |
| `pmsg-heartbeat.sh` + `pmsg-heartbeat.service` | `/usr/local/sbin/` + `/etc/systemd/system/` (enabled) |
| `netconsole-up.sh` + `netconsole-osborn.service` | same; host listener on UDP 6666 (see `scripts/sign_recovery_kx.py` sibling notes in docs/10) |

`systemd-pstore.service` is also enabled (archives /sys/fs/pstore if anything ever appears;
ramoops does NOT survive reboot on osborn so it stays empty).
