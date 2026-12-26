# osborn-mainline

**Smartisan Nut Pro 2（坚果 Pro 2 / osborn / 型号 OS105，Qualcomm SDM660）上的主线 Linux + Arch Linux ARM + Hyprland + Omarchy + OmaMobile Shell 移植记录。**

本仓库把 2026-12-25 ～ 2026-12-26 两天从「锁定 Bootloader 的原厂 Android」一路折腾到「自签 recovery 引导主线内核 → eMMC 上的 Arch + Hyprland + OmaMobile 桌面可用（显示/触控/GPU/Wi‑Fi/中文/听筒音频/麦克风）」的全部经验、设备树、脚本、配置和调研报告整理出来，供后续复现或向上游（sdm660-mainline / OmaMobile）提交时参考。

> ⚠️ **免责声明**：本项目为个人实验记录，按「现状」提供，不保证任何设备安全。仓库**不包含**任何原厂固件、私钥、分区镜像或个人设备标识（序列号 / IMEI / MAC / 真实 SSID / 密码）。Smartisan 的 ABL 锁死且无法官方解锁，改机有变砖风险，操作前请完整备份分区并自备 9008 EDL 恢复手段。

## 状态一览

| 子系统 | 状态 | 说明 |
| --- | --- | --- |
| 引导 | ✅ | ABL 验签只接受自签/原厂 recovery；主线内核 + DTB + 持久 initramfs 打进 recovery 分区，misc 保留 `boot-recovery` BCB |
| 根文件系统 | ✅ | Arch Linux ARM (aarch64) 在 eMMC `/dev/mmcblk1p49`（原 userdata，ext4，47 GiB，label `omamobile-root`） |
| USB 网络 / 调试 | ✅ | NCM + ACM gadget（`usb0=172.16.42.1/24`，主机 `172.16.42.2/24`）+ SSH；主机侧 Node HTTP CONNECT 代理给手机上网 |
| 显示 | ✅ | DSI 面板 TD4310（`tianma,tl060fvms47-00`），msm DRM，1080x2160@60 |
| 触控 | ✅ | Synaptics RMI4（`rmi_i2c`，`Synaptics OSBORN`）/dev/input |
| GPU | ✅ | Adreno 512（freedreno FD512，Mesa 26.3.3），需 `a512_zap.mbn` + `gpio-shared-proxy` |
| 桌面 | ✅ | **纯 Omarchy 4.5.0 桌面**（Hyprland + quickshell Omarchy shell + bar/dock/notifications，scale 2 → 540×1080；OmaMobile 已停用，见 docs/13）；支持四方向旋转（`osborn-rotate` 或显示器面板「屏幕方向」，自动同步触屏校准 transform）；已装常用软件（firefox/mpv/papers/nautilus/loupe/btop/neovim/tmux/ripgrep/fd/fzf/7zip 等） |
| Wi‑Fi | ✅ | WCN3990 / ath10k_snoc：原厂 modem 固件 + QRTR 用户态（pd-mapper/tqftpserv/rmtfs/diag-router）+ 自制 `board-2.bin` + 修改 `firmware-5.bin` 特性位（扫描不再崩） |
| 音频 | 🟡 | 听筒播放 + 内置麦克风通过 PipeWire/UCM2 可用；**外放扬声器（MAX98927）尚未接通**（调研完成，需要 DAI link + 刷 DTB） |
| 中文环境 | ✅ | 系统 locale、Noto CJK；**omarchy-osk 屏幕键盘（aarch64 移植，已替代 wvkbd）+ fcitx5 拼音**（左侧胶囊键短按切换键盘、长按切中英文；支持触屏点击涟漪反馈），GTK / foot / OmaMobile 搜索框均出候选；左侧 Smart key 短按开关键盘、长按切换中英文；横竖屏可通过 `osborn-rotate` 或键盘 `↻` 键切换并持久化（见 docs/12）；OmaMobile 自绘界面仍部分英文 |
| 相机 | 🟡 | IMX386（后主摄）驱动/CCI/CSI 链路 probe 成功并出帧，但 VFE 无 SOF；调研到上游待合并的 SDM660 CAMSS 修复系列（PR #270），尚未应用 |
| 蓝牙 | 🟡 | WCN3990 控制器固件加载成功（`hci0`），BlueZ 已安装并启动；`bluetoothctl list` 仍为空（"No default controller available"），待排查 |
| OpenCode | ✅ | 手机装了 OpenCode v2.6.7（linux‑arm64），导入 MiniMax Token Plan 凭据，默认模型 `minimax-cn-coding-plan/DeepSeek-Flash`，实测可回复 |

## 仓库结构

```
README.md
LICENSE                     MITNC-1.1（kernel DTS/补丁除外，见「许可」）
docs/                       可复现步骤与踩坑记录
  00-overview.md            硬件清单、分区、总体架构
  01-boot-chain.md          自签 recovery、DTB 修正、initramfs、eMMC rootfs、EDL
  02-display-touch-gpu.md   面板 / 触控 / GPU 固件与模块
  03-usb-network.md         NCM gadget、主机 IP/代理、SSH、串口
  04-wifi.md                WCN3990 固件、QRTR 服务、board-2/firmware-5 修复
  05-locale-fonts-ime.md    中文 locale、字体、fcitx5、squeekboard
  06-audio.md               声卡、UCM2、路由、MAX98927 外放调研
  07-camera.md              IMX386 / CAMSS 状态与上游修复线索
  08-bluetooth.md           WCN3990 BT 状态与下一步
  09-opencode.md            手机上安装 OpenCode + MiniMax Token Plan + 路由
  10-stability-pitfalls.md  卡死现象、硬复位、常见坑
  11-upstream-contribution.md  上游贡献格式研究与提交清单
  12-wvkbd-smartkey.md     wvkbd 屏幕键盘 + fcitx5 触屏拼音 + 左侧胶囊键快捷键
  13-omarchy-desktop.md    去掉 OmaMobile、只保留纯 Omarchy 桌面（scale 2、壁纸、回退）
  99-status-todo.md         未完成事项
files/                      手机上实际使用的设备树、UCM、systemd、dotfiles、OpenCode 配置
scripts/                    签名、EDL 刷写、initramfs、Wi-Fi 初始化、主机代理等脚本
patches/                    camss 补丁等
research/                   外放 / 相机 / 蓝牙 / Wi-Fi 调研报告（来自联网检索）
```

## 快速索引

- **想先看结论**：`docs/00-overview.md` 和 `docs/99-status-todo.md`
- **想重做启动链**：`docs/01-boot-chain.md` + `scripts/sign_recovery.py` + `scripts/fh_flash_recovery.py` + `scripts/persist-initramfs/`
- **想修 Wi‑Fi**：`docs/04-wifi.md` + `research/wifi-fix.md`
- **想调音频**：`docs/06-audio.md` + `files/ucm2/`
- **想接外放 / 相机 / 蓝牙**：`docs/06-audio.md`、`docs/07-camera.md`、`docs/08-bluetooth.md` 及 `research/` 三篇报告
- **想向上游提交**：`docs/11-upstream-contribution.md`

## 许可

- 本仓库原创内容采用 **MITNC-1.1（MIT + No Capture License）**，见 `LICENSE`（Copyright © 2026 kingfree (Meimei)）。
- `files/dts/sdm660-smartisan-osborn.dts`、`patches/camss-fixes.patch`、`research/oscar-camera.dtsi` 等内核设备树 / 内核补丁来自 Linux 内核（GPL-2.0-only），遵循其原始许可；`research/` 中引用的上游代码片段版权归原作者。
- 不包含任何厂商固件或二进制（固件需从**你自己手机**的原厂分区提取）。
