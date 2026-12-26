# 04 · Wi‑Fi（WCN3990 / ath10k_snoc）

## 组成

| 层 | 内容 |
| --- | --- |
| Modem 固件 | 原厂 `modem` 分区 p16（vfat `/image`）→ 复制到 `/lib/firmware/qcom/sdm660/osborn/`：`mba.mbn`、`modem.mbn`（56 MB，squash 自 modem.mdt+b00..b28）、`adsp.mbn`、`venus.mbn`、`cdsp.mbn`、`a512_zap.mbn`、`*.jsn`、`wlanmdsp.mbn`（stock c2‑00350） |
| QRTR / modem 用户态 | `qrtr` 1.2、`rmtfs` 1.3、`pd-mapper` 1.1、`tqftpserv` 1.3、`diag-router`（linux-msm/diag 23c12c1 + OmaMobile unix-socket 补丁）。systemd units 见 `files/systemd/{pd-mapper,tqftpserv,rmtfs,diag-router}.service` |
| rmtfs 数据 | `/var/lib/rmtfs/{modemst1→mmcblk1p33, modemst2→p34, fsc→p31, fsg→p6}` 符号链接；rmtfs 以 `-r -P -v -o /var/lib/rmtfs` 只读影子运行 |
| WLAN 启动 | `files/bin/osborn-wifi-init` + `files/systemd/osborn-wifi-init.service`：起 QRTR 服务、`modprobe ath10k_snoc`、在 `/sys/class/remoteproc/` 找到 `4080000.remoteproc` 写 `start`、等 `wlan0` 出现（打印 `OSBORN_WIFI_WLAN0_READY`） |
| 固件补丁 | `board-2.bin`（自制）与 `firmware-5.bin`（改了特性位） |

## 关键修复 1：board-2.bin 必须来自本机原厂 `bdwlan.bin`

原厂 `wlanmdsp.mbn`（`WLAN.HL.1.0.1.c2-00350`）配 linux‑firmware 的通用 `board-2.bin` 会 2 秒后 firmware crash 循环。用本机 modem 分区里的原厂 `bdwlan.bin`（19152 B）按 ath10k board‑2 格式封装成 `board-2.bin`（脚本 `scripts/mk_board2.py`，名字含 `bus=snoc,qmi-board-id=ff,qmi-chip-id=140` 等）→ 放到：

```
/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin
```

之后 WLAN 正常启动并出现 `wlan0`。

## 关键修复 2：firmware-5.bin 打开「老固件兼容」特性位（解决扫描崩溃）

**症状**：`wlan0` 有了，但 `iw dev wlan0 scan` / NetworkManager 扫描时 modem 里的 WLAN RT 崩溃：
`qcom-q6v5-mss 4080000.remoteproc: fatal error received: err_qdi.c:459:EX:wlan_process:1:WLAN RT`，remoteproc 自动恢复；NetworkManager 扫描时甚至导致内核 `watchdog: BUG: soft lockup` 挂死。

**根因**：不是固件太老本身。sdm660‑mainline 的 ath10k 驱动已经内置对老固件的 workaround（WMI channel‑stat / quiet‑mode / 5G 被动扫描），但由固件描述符特性位 23–25 控制，而手机上的 60 字节 `firmware-5.bin` 只声明了 `wowlan,mgmt-tx-by-ref,non-bmi`。

**修复**（`sdm660-mainline/qca-swiss-army-knife` 的 `ath10k-fwencoder`）：

```sh
ath10k-fwencoder --modify \
  --features=wowlan,mgmt-tx-by-ref,non-bmi,no-chan-stat-event,no-quiet-mode,passive-scan-5ghz \
  firmware-5.bin
```

把生成的 `firmware-5.bin` 放到 `/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin`（并复制到 `/lib/firmware/qcom/sdm660/osborn/firmware-5.bin`）。驱动日志应显示：

```
features wowlan,mgmt-tx-by-reference,non-bmi,no-chan-stat-event,no-quiet-mode,passive-scan-5ghz
```

**验证**：连续 6 次 `iw dev wlan0 scan` 全部 rc=0、9–11 个 BSS（2.4G+5G），remoteproc 保持 running、无 crash / watchdog；`nmcli device wifi list` 正常；`osborn-wifi-init.service` 与 `NetworkManager.service` enable 后重启自动激活 `wlan0`。5 GHz 因为 passive-scan 稍慢。

**不需要**：换 `wlanmdsp.mbn`（保持 stock c2‑00350）、重新编译内核或换内核。

## NetworkManager 配置

- `/etc/NetworkManager/conf.d/10-omamobile-usb.conf`：`unmanaged-devices=interface-name:usb0`（`files/systemd/10-omamobile-usb.conf`）。
- 静态路由（可选）：让默认出口优先走旁路由/科学网关，同时保留 DHCP 网关作为备用：

```sh
nmcli connection modify <SSID> ipv4.routes "0.0.0.0/0 192.168.0.50 50"
nmcli connection up <SSID>
# ip route: default via 192.168.0.50 proto static metric 50
#           default via 192.168.0.1  proto dhcp   metric 600
```

## 文件

- `scripts/mk_board2.py`（自制 board-2.bin）
- `research/wifi-fix.md`（根因与说明）
- 原项目还含 `osborn-wifi-init` 与 QRTR daemons 源码构建脚本：`scripts/build_daemons.sh`、`scripts/setup_wifi_services.sh`、`scripts/mk_wifi_init.sh`
