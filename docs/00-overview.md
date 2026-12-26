# 00 · 硬件清单与总体架构

## 设备

| 项 | 值 |
| --- | --- |
| 型号 | Smartisan Nut Pro 2 / 坚果 Pro 2 / OS105，codename **osborn** |
| SoC | Qualcomm SDM660（4×Kryo 260 Gold + 4×Kryo 260 Silver，Adreno 512） |
| RAM / 存储 | 4 GB / 64 GB eMMC 5.1（`DH6DMB`，eMMC 在主线里是 `/dev/mmcblk1`，不是 mmcblk0） |
| 屏幕 | 5.99" 1080×2160 DSI，TD4310 TDDI 面板（`tianma,tl060fvms47-00`，面板与触控共用 reset GPIO53） |
| 触控 | Synaptics DSX / RMI4，I²C 0x4b（`Synaptics OSBORN` fw 2778326） |
| PMIC | PM660 + PM660L（WLED 背光、模拟 codec、SMB1351 并联充电） |
| Wi‑Fi / BT | WCN3990（ath10k_snoc + QCA UART BT） |
| 音频 | PM660L 模拟 codec（`qcom,pm8916-wcd-analog-codec`）+ LPASS 数字 codec（`msm8916-wcd-digital-codec`），LPI_MI2S 内部连接；外放是 I²C2 0x3a 的 **MAX98927**（reset GPIO43，接 **SECONDARY MI2S**：GPIO24 SCK / 25 WS / 26 SD0 / 27 SD1） |
| 相机 | 后主摄 **IMX386**（CCI0，0x1a，4-lane，24 MHz MCLK，reset GPIO48），后副摄 s5k4e8（CCI1），前摄 s5k3p8sp（CCI1） |
| 按键 | Vol Down = TLMM GPIO42，Vol Up = PM660 PON resin，Smart key = GPIO44 |

原厂信息来自只读 adb 采集与反编译原厂 DTB（见原项目 `osborn/hw/`，本仓库不含 dump 文件）。

## 主线系统架构

```
ABL (locked, verified boot)
  └─ 仅接受 boot / recovery 分区的签名镜像（Qualcomm factory test cert, BootSignature）
       │  我们不改 boot（验证失败会退回 fastboot），而是写 recovery 分区：
       ▼
recovery 分区 p10（64 MiB，自签）＝ gzip(Image 7.4.0-sdm660) + DTB + initramfs-persist
misc 分区 p36：BCB = "boot-recovery" / "recovery"
       │
       ▼
initramfs（busybox + dropbear，USB CDC NCM + ACM gadget）
  ├─ usb0 = 172.16.42.1/24，主机 172.16.42.2/24
  ├─ 挂载 /dev/mmcblk1p49 (ext4, LABEL=omamobile-root) → /newroot
  ├─ 成功 → switch_root /newroot /sbin/init  （挂载失败则停在 dropbear shell，可救砖）
  ▼
Arch Linux ARM (aarch64)
  ├─ systemd-networkd: usb0 172.16.42.1/24；sshd；serial-getty@ttyGS0
  ├─ getty@tty1 自动登录 osborn → .bash_profile → start-hyprland
  ├─ Hyprland 0.57.2 + quickshell (Omarchy 4.5 + OmaMobile Shell)
  ├─ PipeWire / WirePlumber + UCM2 (files/ucm2)
  ├─ NetworkManager (wlan0；usb0 unmanaged)
  └─ QRTR 用户态: pd-mapper / tqftpserv / rmtfs / diag-router + osborn-wifi-init
```

## eMMC 分区（GPT，LUN0，单槽无 A/B）

主线里整盘是 `/dev/mmcblk1`，关键分区（GPT dump 见原项目，未入库）：

| 分区 | LBA 起始 | 大小 | 用途 |
| --- | --- | --- | --- |
| p6 `fsg` | — | small | rmtfs fsg |
| p9 `boot` | 393216 | 64 MiB | 原厂 Android boot（未改） |
| p10 `recovery` | 524288 | 64 MiB | **我们的自签主线 recovery** |
| p16 `modem` | — | 110 MiB | vfat，`/image` 下有原厂 modem/WLAN/BT/ADSP 等全部固件（只读提取用） |
| p27 `logfs` | 1179648 | 8 MiB | 早期调试日志环 |
| p31 `fsc` / p33 `modemst1` / p34 `modemst2` / p35 `persist` | — | — | rmtfs 符号链接指向 p33/p34/p31/p6（只读） |
| p36 `misc` | 1515544 | 2 MiB | BCB `boot-recovery` |
| p43 `system` | — | 3.5 GiB | 原厂 Android system（未挂载；a512_zap 等固件来源） |
| p49 `userdata` | 23724032 | 47 GiB | **Arch rootfs**（ext4，LABEL=omamobile-root） |

备份：原厂 44 个分区（不含 system/userdata）在操作前已用 EDL 备份并校验；本仓库不包含任何分区镜像。

## 为什么是「自签 recovery」而不是 kexec / 刷 boot

- Smartisan 没有官方解锁；`fastboot` 被阉割（只有 `getvar` / `oem device-info` / `reboot` / `reboot-edl`）。
- 逆向 ABL 发现解锁状态来自 TZ secure state（不是 devinfo 分区），无法软件解锁；实测改 devinfo、改 boot cmdline 都会被验签拦下（验证失败会退回 fastboot，不会死砖）。
- ABL 对 recovery 分区的签名验证接受 **Qualcomm factory test 证书**（testkey，AOSP testkey 同款 BootSignature），所以可以把主线内核 + DTB + initramfs 打包成 Android boot v0 格式并用 testkey 签名放进 recovery；`misc` 写 BCB 让 ABL 启动 recovery。
