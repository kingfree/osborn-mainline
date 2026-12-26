# 14 · 显示器设置面板新增「屏幕方向」+ 四方向旋转（含触屏校准同步）

## 功能

Omarchy 桌面 bar 右侧的 **显示器面板**（`omarchy.monitor`，`/usr/share/omarchy/shell/plugins/panels/monitor/Panel.qml`）原有：亮度、文字大小、缩放（1/1.25/1.6/2/3/4x）、多显示器开关。
现在新增 **屏幕方向（Orientation）** 区块，4 个按钮：`0°`（正常）、`90°`（顺时针 90°）、`180°`（倒置）、`270°`（逆时针 90°），当前方向高亮；也支持键盘光标（j/k 选区块、h/l 选按钮、Enter 应用）。

点击后调用 `/usr/local/bin/osborn-rotate <normal|right|inverted|left>`：
- 修改 `~/.config/hypr/monitors.lua` 第 8 行 `hl.monitor({ output = "", ..., scale = omarchy_monitor_scale, transform = N })`（N=0/1/2/3）；
- **同步旋转触屏（修复旋转后点击错位）**：在 monitors.lua 末尾维护
  `hl.config({ input = { touchdevice = { transform = Tt } } })`，其中 **Tt = (4 - N) % 4**（N=0→0，1→3，2→2，3→1）。
  原因：Hyprland 0.57.2 的 `Touch.cpp` 只用 libinput 归一化坐标 × 显示器逻辑尺寸，**不会**自动跟随输出的 `transform` 旋转；只有 `input:touchdevice:transform` 设置的 libinput 校准矩阵（`InputManager.hpp` 的 `MATRICES[Tt]`）能改变触摸坐标。必须取输出 transform 的逆变换，否则横屏/倒置后点击位置会旋转错位/缩放错误（例如横屏时未设置的话：逻辑 x = 原始 x，逻辑 y = 原始 y/4）。该配置项标记为 `REFRESH_INPUT_DEVICES`，`hyprctl reload` 即生效；
- wvkbd 自动随输出尺寸切换竖屏/横屏布局；
- 面板刷新后通过 `omarchy-monitor-state` 读取 `transform` 高亮当前按钮。

`osborn-rotate` 命令行：`normal|right|inverted|left|90|180|270|toggle|portrait|landscape|status`（`toggle` 仍是 0↔1）。

## 修改的文件

| 文件 | 目标路径 | 改动 |
| --- | --- | --- |
| `files/omarchy/monitor/Panel.qml` | `/usr/share/omarchy/shell/plugins/panels/monitor/Panel.qml` | 新增 orientation 状态/区块/4 个 `OrientationPill` 按钮、键盘光标导航、`setOrientation()`（调 `osborn-rotate`）、解析 `omarchy-monitor-state` 新输出行、`stateIpc` 加 `transform` 字段 |
| `files/omarchy/monitor/omarchy-monitor-state` | `/usr/bin/omarchy-monitor-state` | 末尾追加一行：focused monitor 的 `transform`（0–3） |
| `files/omarchy/monitor/shell-en.json` / `shell-zh.json` | `/usr/share/omarchy/default/i18n/{en,zh-CN}/shell.json` | 新增 `monitor.orientation`（ORIENTATION / 屏幕方向） |
| `files/bin/osborn-rotate` | `/usr/local/bin/osborn-rotate` | 四方向显式参数；写入输出 transform 的同时写入 `hl.config({ input = { touchdevice = { transform = (4-N)%4 } } })` |

## 安装 / 重新应用

Omarchy 更新可能覆盖系统路径下的 QML/脚本/i18n 文件；更新后重新执行：

```sh
# 在手机 root 下：
bash files/omarchy/monitor/install.sh
# 然后以 osborn 重启 quickshell 会话壳（或重启手机）：
runuser -u osborn -- env HOME=/home/osborn XDG_RUNTIME_DIR=/run/user/1001 \
  WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus \
  omarchy-restart-shell
```

原始文件备份在手机 `/root/omarchy-monitor-orig/`。另：`omarchy-shell` 命令行依赖 `socat`（原先手机未装导致报 "omarchy-shell is not responding"），已通过 pacman 安装。

## 验证（真机已完成）

- 四方向命令行：`osborn-rotate normal|right|inverted|left` 后 `hyprctl monitors` 的 transform 为 0/1/2/3，逻辑分辨率 540×1080（0/2）或 1080×540（1/3），wvkbd 自动重建；`hyprctl getoption input:touchdevice:transform` 依次为 **0/3/2/1**。
- 触屏映射（wvkbd `-D` 打印 `get key: +x+y`）：四个方向点按 → 0/2 竖屏布局命中 q 键 `+27+75`；1/3 横屏布局命中 q 键 `+166+15`，与预期完全一致。
- 面板触摸（`tap.py` 模拟真实触摸）：竖屏点 `90°` → status=1/触屏 transform=3，面板保持打开并高亮 90°；再横屏点 `180°` → 2/2；倒置点 `270°` → 3/1；270° 横屏点 `0°` → 0/0。全程点击位置与画面按钮一致。截图：`mp_after90.png`、`mp_180.png`、`mp_270.png`、`mp_0.png`。

## 陀螺仪自动旋转

调研见 `research/gyro-autorotate-research.md`（结论：传感器走 ADSP/SSC，主线驱动 `qcom_sns_reg`/`qcom_smgr*` 已齐，只缺 `sns.reg` 注册表固件，可从手机 persist 分区 `/dev/mmcblk1p35` 的 `/sensors/sns.reg` 用 debugfs 只读提取；装 `iio-sensor-proxy` 后由守护 `files/bin/osborn-autorotate` 读加速度计方向并调 `osborn-rotate`，带稳定窗口/手动让位/自动回退；目前仅调研与准备代码，未在手机启用）。

## 相关

- 缩放 (1x/2x/...) 时保持旋转与触屏同步：见 `docs/15-omarchy-osk.md` 第 3 节（修补 `omarchy-hyprland-monitor-scaling`）。
- 触屏点击涟漪反馈：见 `docs/15-omarchy-osk.md` 第 2 节（`osborn-touch` + `osborn-touchd`）。
