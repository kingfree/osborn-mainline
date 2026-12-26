# 99 · 未完成事项 / 下一步

## 外放扬声器（MAX98927）
- 按 `docs/06-audio.md` + `research/speaker-max98927.md` 改 DTS（SECONDARY_MI2S_RX dai、sec_mi2s pinctrl GPIO24–27、sec-mi2s-dai-link → speaker_amp、interleave_mode=0）、开 `CONFIG_SND_SOC_MAX98927=m`、UCM 加 Speaker 设备。
- 改 DTB 需要重新签名并刷 recovery（或先只加载 `snd-soc-max98927.ko` 做 I²C probe 验证）；注意每次刷 DTB 有卡死风险。

## 相机（IMX386）
- 应用 sdm660-mainline PR #270 的 CAMSS 修复（TOP GDSC 第 3 个 power domain、ISPIF reset 保留 VFE genpd link、CSIPHY 269.333 MHz、vdda/vdd_sec 真稳压器）；再按 `research/camera-bringup-plan.md` 测试全分辨率 4032×3016（link 800 MHz）、手动 media-ctl/v4l2-ctl raw 抓帧。
- 后副摄 s5k4e8、前摄 s5k3p8sp 无主线驱动。
- 推流异常后手机可能卡死 → 硬复位。

## 蓝牙
- 内核已显示 hci0 固件加载成功、BlueZ 已装并运行，但 mgmt 看不到控制器（`bluetoothctl list` 空）。下一步排查 hci_uart/qca probe 为何没有注册 hdev（重载模块、看 `/sys/class/bluetooth/hci0` 属性、重启后立即检查、尝试 `btmgmt --index 0 info`），再验证扫描/配对/A2DP（PipeWire bluez5）。

## 中文界面 / 输入法
- OmaMobile 自绘 QML 页面（Search apps…、Display、About this device 等）仍是英文，可手工汉化（不改上游则做本地覆盖）。
- squeekboard 触屏拼音不可用（Hyprland 单 input-method 槽冲突）；可考虑 wvkbd/Tactus 类发虚拟键盘事件的 OSK 或 fcitx5 的 OSK 集成。

## 其他
- 壁纸黑色（omarchy-theme-set catppuccin 后 background 不显示）。
- `omarchy-provision-user` 收尾（mise 已装，可重跑完成 finalize-user 标记）。
- `cdsp` remoteproc 加载 -22 未修；`physmem imem` 读失败（不影响使用）。
- 当前内核 Image 仍是带 KXDBG 调试打印的 #2；干净版 Image 已拷到手机 `/boot/Image.new`，需要时重新签名并替换 recovery。
- 屏幕键盘与 fcitx5 的 Wayland 输入法槽冲突是架构性限制，彻底解决需换 OSK。
- Wi‑Fi 若需自动优先走旁路由：NetworkManager 连接里加 `ipv4.routes "0.0.0.0/0 <gateway> 50"`（已在手机上验证可行）。
- OpenCode：后台 `opencode serve --service` 常驻约 290 MB；手机内存 3.6 GB，注意负载。二进制在异常掉电后可能损坏（校验 sha256）。
