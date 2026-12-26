# 15 · omarchy-osk 接替 wvkbd + 触屏点击涟漪反馈 + 缩放/触屏同步修复

## 1. omarchy-osk（aarch64 移植，已替代 wvkbd）

- 上游 omarchy-osk（Rust，GPL-3.0-only，2026 年的 v0.1.3）原本只支持 x86_64；移植产物在 `files/omarchy/osk/`：
  - `artifacts/omarchy-osk-aarch64-osborn.tar.gz`：交叉编译好的 aarch64 二进制 + `bin/` 启动脚本 + `data/` 词典布局（WSL Ubuntu-26.04 + `aarch64-unknown-linux-gnu` 工具链编译，Rust 源码零改动）；
  - `artifacts/install-aarch64.sh` / `uninstall-aarch64.sh`：装到 `/opt/omarchy-osk`，在 `/usr/local/bin` 建 `omarchy-osk / omarchy-oskd / omarchy-osk-toggle / omarchy-osk-restart / omarchy-osk-autoshow` 软链；配置 `~/.config/omarchy-osk/config`（空 = 用启动器默认：竖屏高度比 0.34、横屏 0.50，xkb 跟 Hyprland，语言 en + fcitx5 中文）；
  - `patches/omarchy-osk-aarch64-osborn.patch`：对上游启动脚本的改动（去掉 x86_64 检查、数据目录、字号按较小行高、横竖屏高度比）；
  - `REPORT.md`：完整移植与测试记录。
- **原理**：默认不带 `--auto` 时不绑定 `zwp_input_method_v2`，按键走 `zwp_virtual_keyboard_v1`（与 wvkbd 相同路径），所以 fcitx5 继续拥有 Hyprland 输入法槽，拼音候选条正常（横屏实测 nihao → 你好，竖屏实测候选条正常弹出）。
- **快捷键**：`autostart.lua` 改为 `omarchy-osk --hidden`；`osborn-smartkey` 短按改为切 `omarchy-oskd`（`pkill -RTMIN -x omarchy-oskd` 切换显隐；没在跑则 `setsid omarchy-osk` 显示启动），长按仍是 fcitx5 pinyin ↔ keyboard-us。`/usr/local/bin/omarchy-osk-toggle` 做同样的事，可命令行使用。
- **旋转适配**：`osborn-rotate` 在 `hyprctl reload` 后若 `omarchy-oskd` 在运行则调用 `omarchy-osk-restart`，按新方向重算高度：竖屏 540×367 逻辑像素（层 `0 713 540 367`），横屏 1080×270 逻辑像素（层 `0 270 1080 270`）。`omarchy-hyprland-monitor-scaling` 缩放后也调用它。
- **自动弹收**（`omarchy-osk-autoshow`，fcitx5 VirtualKeyboard D-Bus 前端）随包安装为 `/etc/systemd/user/omarchy-osk-autoshow.service`，**未启用**（实验性，自动测试被卡死打断）；当前用左侧胶囊键手动开关。
- wvkbd 已从自启和快捷键移除；`/usr/local/bin/wvkbd-mobintl` 二进制与源码（`/opt/wvkbd-src`、`patches/wvkbd-osborn-keyboard.patch`）保留作回退。

## 2. 触屏点击涟漪反馈（osborn-touch）

- 目的：每次点击屏幕都能立刻看到触点位置与是否被识别（也方便排查坐标映射）。
- 组成（`files/omarchy/touch-feedback/`、`files/bin/osborn-touchd`）：
  - `~/.local/share/osborn-touch/shell.qml`：独立 Quickshell 配置，`PanelWindow` 全屏、`WlrLayer.Overlay`、`mask: Region {}` 完全穿透不拦截触摸；点击处画蓝紫圆环（scale 0.45→1.6、opacity 0.95→0，420ms）+ 中心圆点后自动销毁；保留 IPC `osborn.touch tap X Y`（调试用）。
  - 同一 QML 里 `Process { command: ["/usr/local/bin/osborn-touchd", "--stream"]; stdout: SplitParser ... }`：无需每次点击启动 IPC 子进程（实测 `qs ipc` 单次约 0.36s，太慢），延迟降到毫秒级。
  - `/usr/local/bin/osborn-touchd`（Python3，桌面用户 osborn，已在 input 组）：扫描 `Synaptics OSBORN`（以及测试用的 `osborn-test-touch`）evdev 设备，读取 MT 协议 B 事件（slot / tracking_id / position_x,y / SYN_REPORT），一次按下打印一行 `X Y`。坐标映射：`hyprctl monitors -j` 取 focused 输出的 width/height/scale/transform，归一化原始坐标后按 libinput 矩阵 `(4-transform)%4` 做逆变换（与 `input:touchdevice:transform` 完全一致），再乘旋转后的逻辑尺寸。hyprctl 结果缓存 1s；设备每 0.5s 重扫以支持热插拔测试设备。
- 自启：`autostart.lua` 增加一行 `quickshell -n -p /home/osborn/.local/share/osborn-touch/shell.qml`（daemon 由 overlay 的子进程启动，不需要单独自启）。
- 验证：竖屏 2x tap 原始 (270,540) → 映射逻辑 (135,270) → 截图涟漪圆心正好落在物理 (270,540)（`ripple5.png`）；真正用手指点状态栏也能看到涟漪（`ripple4.png`）；横竖屏坐标公式与 `input:touchdevice:transform=(4-t)%4` 一致（见 docs/14 的四方向验证）。

## 3. 为什么改成 1x 后触摸不响应（已修）

- 现象：在 **横屏** 下把缩放改成 1x 后，屏幕弹回竖屏且触摸完全错位。
- 根因：`omarchy-hyprland-monitor-scaling` 会写一条只针对 `DSI-1` 的规则 `hl.monitor({ output="DSI-1", mode=..., scale=1 })`（`hyprctl eval` + 持久化到 `monitors.lua`）。这条专属规则覆盖了通配规则里的 `transform = 1`，所以显示变回竖屏；但 `monitors.lua` 末尾的触屏 `input:touchdevice:transform = 3` 还是横屏的逆变换 → 显示与触摸旋转不同步，表现为触摸无响应/点到别处。1x 本身没问题（竖屏 1x 实测可点 `2x` 按钮恢复）。
- 修复：`files/omarchy/monitor/omarchy-hyprland-monitor-scaling`（安装到 `/usr/bin/`）在 `set_scale` 里读取当前 `transform`：
  - `hyprctl eval hl.monitor(...)` 带上 `transform = N`；
  - `persist_scale` 用 python 把 `output="DSI-1"` 那条规则的 `transform` 同步为 N（N=0 时省略）；
  - 缩放后若 `omarchy-oskd` 在跑则 `omarchy-osk-restart` 重算键盘高度。
- 验证：`rotate right` 后执行 `omarchy-hyprland-monitor-scaling 1` → scale=1 / monitor transform=1 / touch transform=3（一致），再改回 2 保持 transform=1 / touch=3；`monitors.lua` 规则为 `scale = 1, transform = 1`。
- 另：`monitors.lua` 已恢复干净默认（scale=2、gdk_scale=2、无 DSI-1 专属缩放规则）。

## 4. 桌面恢复默认 & 背景不加载

- 背景黑屏根因：切换到 Catppuccin Latte 后壁纸是 webp，新版 Omarchy shell 的 `Background.qml` 用 `magick identify` 探测尺寸；手机没装 `imagemagick` 导致探测失败不显示；期间还遇到主题切换被内核卡死打断，`current/theme` 下 33 个文件全是 0 字节。已安装 `imagemagick` 并重新完整执行 `omarchy theme set Catppuccin`（33/33 文件非空，默认深色主题 + 壁纸恢复）。
- 被改乱的设置：`~/.config/omarchy/shell.json` 被删掉 menu/elsewhen 等默认组件；已用 `/usr/share/omarchy/config/omarchy/shell.json` 还原（仅保留 `idle.lock=0 / idle.screensaver=0` 关闭手机自动锁屏）；`omarchy branding about/screensaver reset`、`omarchy display text size reset`；关闭残留的 OmaMobile PIN 窗口。原配置备份在手机 `/home/osborn/desktop-settings-backup-20261226-1451.tgz`。
- 注意：Omarchy 更新会覆盖 `/usr/share/omarchy/...`、`/usr/bin/omarchy-*`、`/usr/bin/omarchy-monitor-state`、i18n 文件，更新后重跑 `files/omarchy/monitor/install.sh` 与 `files/omarchy/touch-feedback/install.sh`。

## 5. 相关文件

| 文件 | 说明 |
| --- | --- |
| `files/omarchy/osk/` | omarchy-osk aarch64 移植产物、补丁、REPORT |
| `files/omarchy/touch-feedback/shell.qml` + `install.sh` | 点击涟漪 overlay |
| `files/bin/osborn-touchd` | 触摸事件读取 + 坐标映射（stdout 流） |
| `files/omarchy/monitor/` | 显示器面板方向 UI、`omarchy-monitor-state`、i18n、缩放补丁脚本、install.sh |
| `files/bin/osborn-rotate` | 四方向旋转 + 触屏校准同步 + 重启 omarchy-osk |
| `files/bin/osborn-smartkey`、`files/dotfiles/hypr-autostart.lua` | 胶囊键改控 omarchy-osk；自启 omarchy-osk + fcitx5 + 涟漪 overlay |
