# files/ — 手机上实际使用的配置

| 路径 | 放到手机哪里 |
| --- | --- |
| `dts/sdm660-smartisan-osborn.dts` | 内核源码 `arch/arm64/boot/dts/qcom/`（GPL-2.0；含 SPDX） |
| `dts/GAPS.md` | 设备树/驱动缺口笔记（非运行文件） |
| `ucm2/Qualcomm/sdm660-osborn/HiFi.conf` | `/usr/share/alsa/ucm2/Qualcomm/sdm660-osborn/HiFi.conf` |
| `ucm2/conf.d/sdm660/sdm660.conf` | `/usr/share/alsa/ucm2/conf.d/sdm660/sdm660.conf`（并复制为 `conf.d/S2/S2.conf`） |
| `omamobile/50-qt-im-wayland.conf` | `/usr/lib/omamobile/shell-env.d/50-qt-im-wayland.conf` |
| `systemd/{pd-mapper,tqftpserv,rmtfs,diag-router,osborn-wifi-init}.service` | `/etc/systemd/system/` |
| `systemd/10-usb0.network` | `/etc/systemd/network/` |
| `systemd/getty-tty1-autologin.conf` | `/etc/systemd/system/getty@tty1.service.d/autologin.conf` |
| `systemd/osborn-modules-load.conf` | `/etc/modules-load.d/osborn.conf` |
| `systemd/10-osborn.sudoers` | `/etc/sudoers.d/10-osborn`（chmod 440） |
| `systemd/10-omamobile-usb.conf` | `/etc/NetworkManager/conf.d/10-omamobile-usb.conf` |
| `bin/osborn-wifi-init` | `/usr/local/bin/osborn-wifi-init`（chmod 755） |
| `dotfiles/bash_profile` | `/home/osborn/.bash_profile` |
| `dotfiles/hypr-autostart.lua` | `/home/osborn/.config/hypr/autostart.lua`（在 Omarchy/OmaMobile 默认基础上追加） |
| `dotfiles/fcitx5-profile` | `/home/osborn/.config/fcitx5/profile` |
| `dotfiles/locale.conf` | `/etc/locale.conf` |
| `opencode/opencode.json` | `/home/osborn/.config/opencode/opencode.json` |

> systemd unit 文件是根据调试脚本/手机上的配置整理的可参考版本（`osborn-wifi-init.service`、`diag-router.service` 的字段为合理重建），按需微调。
