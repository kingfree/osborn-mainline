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

## 1.1 Fn 功能键层（Rust 版补上 F1–F12）

- 讨论 #10028 是更早的 C/C++ 版 omarchy-osk（ekollof），主键盘常驻 Esc/数字行/Tab/Ctrl/Alt/Super/方向键；我们用的是 wouter-leistra 的 Rust 重写版 v0.1.3，原版只有三层：ABC / `?123`(SYM) / `=<`(SYM2，含 Esc/Tab/Ctrl/Alt/Super/方向键/Home/End/PgUp/PgDn)，没有 F1–F12。
- 已修改 `src/keyboard.rs`（补丁 `files/omarchy/osk/patches/omarchy-osk-osborn-fn-layer.patch`）：
  - 新增第 4 层 `fn`（`FN=3, NUM_LAYOUTS=4`）；
  - `=< ` 页把不常用的 `§` 换成 `Fn` 键；
  - Fn 层：第一行 `F1–F12`，第二行 `Ins Home PgUp PgDn End Del Esc Tab ← ↓ ↑ →`，底行 `=<` 返回 + 空格/./Enter/隐藏键；
  - 补全 `KEY_F1..KEY_F12/KEY_INSERT/KEY_DELETE/KEY_SYSRQ` 键码与 layout 名 `fn`。
- 交叉编译出的新 aarch64 二进制替换到手机 `/opt/omarchy-osk/bin/omarchy-oskd`（原版备份为 `omarchy-oskd.orig`，仓库 `files/omarchy/osk/artifacts/omarchy-oskd` 同步更新为含 Fn 层版本，sha256 `31c63d176f56e6e1ea2e0a088fbd39191040462f5fbbcefe6ef03dca0bf9da66`）。真机触摸 `?123 → =< → Fn` 已确认显示完整 Fn 层（截图 `fn_layer.png`）。

## 2. 触屏点击涟漪反馈（osborn-touch）

- 目的：每次点击屏幕都能立刻看到触点位置与是否被识别（也方便排查坐标映射）。
- 组成（`files/omarchy/touch-feedback/`、`files/bin/osborn-touchd`）：
  - `~/.local/share/osborn-touch/shell.qml`：独立 Quickshell 配置，`PanelWindow` 全屏、`WlrLayer.Overlay`、`mask: Region {}` 完全穿透不拦截触摸；点击处画蓝紫圆环（scale 0.45→1.6、opacity 0.95→0，420ms）+ 中心圆点后自动销毁；保留 IPC `osborn.touch tap X Y`（调试用）。
  - 同一 QML 里 `Process { command: ["/usr/local/bin/osborn-touchd", "--stream"]; stdout: SplitParser ... }`：无需每次点击启动 IPC 子进程（实测 `qs ipc` 单次约 0.36s，太慢），延迟降到毫秒级。
  - `/usr/local/bin/osborn-touchd`（Python3，桌面用户 osborn，已在 input 组）：扫描 `Synaptics OSBORN`（以及测试用的 `osborn-test-touch`）evdev 设备，读取 MT 协议 B 事件（slot / tracking_id / position_x,y / SYN_REPORT），一次按下打印一行 `X Y`。坐标映射：`hyprctl monitors -j` 取 focused 输出的 width/height/scale/transform，归一化原始坐标后按 libinput 矩阵 `(4-transform)%4` 做逆变换（与 `input:touchdevice:transform` 完全一致），再乘旋转后的逻辑尺寸。hyprctl 结果缓存 1s；设备每 0.5s 重扫以支持热插拔测试设备。
- 自启：`autostart.lua` 增加一行 `quickshell -n -p /home/osborn/.local/share/osborn-touch/shell.qml`（daemon 由 overlay 的子进程启动，不需要单独自启）。
- 颜色跟随主题：overlay 读取 `~/.local/state/omarchy/current/theme/colors.toml` 的 `accent`（没有则 `blue`），并在主题切换后每 2.5s reload 该文件，切主题后涟漪颜色自动变化。
- 验证：竖屏 2x tap 原始 (270,540) → 映射逻辑 (135,270) → 截图涟漪圆心正好落在物理 (270,540)（`ripple5.png`）；真正用手指点状态栏也能看到涟漪（`ripple4.png`）；横竖屏坐标公式与 `input:touchdevice:transform=(4-t)%4` 一致（见 docs/14 的四方向验证）。
- **2026-12-27：已换成原生 Rust 客户端（省 ~140 MB）**。原来的独立 Quickshell overlay 单进程 PSS 144 MB（只为画一个圆环却背了整个 Qt/QML/Mesa 运行时），加上 Python `osborn-touchd` 11 MB。现改用 `files/omarchy/touch-feedback/ripple/`（`osborn-ripple`）：`wayland-client` + `wl_shm` + `wlr-layer-shell`，直接读 evdev、`hyprctl monitors -j` 解析顶层对象取 focused monitor 的 width/height/scale/transform（含嵌套对象），同样的圆环（scale 0.45→1.6、opacity 0.95→0、420 ms OutCubic）+ 中心圆点（0.85→0、280 ms）动画，颜色仍每 2.5s 读主题 `colors.toml` 的 `accent`；只绘制/排放脏矩形，PSS 约 1–10 MB。`autostart.lua` 改为 `o.launch_on_start("/usr/local/bin/osborn-ripple")`；旧 `shell.qml` / `osborn-touchd` 保留可回退。已用 uinput 测试触摸验证：原始 (800,1600) → 日志 `tap logical 400,800` → 差分截图圆环/圆点圆心正好在物理 (800,1600)。详见 `docs/16-desktop-memory-slimming.md`。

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

## 6. 后续修复记录（2026-12-26 晚）

- **Wayland 诊断提示**：根因是 `~/.bash_profile` 里手动导出的 `GTK_IM_MODULE=fcitx5`（Wayland 下 GTK 走 text-input-v3 + fcitx5 waylandim，不需要 IM 模块，设置后 fcitx5 会弹“Wayland 诊断”推荐取消）。已更新 `files/dotfiles/bash_profile`：去掉 `GTK_IM_MODULE`，QT/SDL 改为 Omarchy 默认 `fcitx`，保留 XMODIFIERS/INPUT_METHOD；当前会话用 `systemctl --user unset-environment GTK_IM_MODULE` + 以无 GTK_IM_MODULE 环境重启 fcitx5 生效。
- **应用菜单图标**：所有 Omarchy 主题的 `icons.theme` 都是 `Yaru-*`（如 matte-black→Yaru-red），但手机只装了 Adwaita/hicolor，没装 `yaru-icon-theme`（omarchy 仓库包，43 MiB 下载），导致菜单/dock 图标缺失去回退。已安装 `yaru-icon-theme` 并随 `pacman -Syu` 更新系统。

## 7. 应用菜单图标、dock 与 foot 验证（2026-12-26 晚）

- **应用菜单图标**：安装 `yaru-icon-theme 27.04.0-3`（omarchy 仓库，43 MiB）后 `/usr/share/icons` 出现 `Yaru / Yaru-blue / Yaru-red / Yaru-purple / Yaru-sage / ...`，所有 Omarchy 主题的 `icons.theme`（如 matte-black→Yaru-red）都能解析，菜单图标不再回退为空白/通用图标。
- **dock / 多余 Web 应用**：`~/.local/share/applications` 里的 Web App 快捷方式（Basecamp/Discord/Google */HEY/WhatsApp/X/YouTube/Zoom）依赖 Chromium，其图标名（basecamp/hey/whatsapp/x/youtube/zoom）在图标主题里并不存在且 chromium 未安装；已移到 `/home/osborn/backup-webapps/` 备份。`shell.json` 的 `dock.pinned` 改为已安装应用 `["org.gnome.Nautilus","firefox","foot","org.gnome.Loupe","org.gnome.Papers","org.gnome.Calculator"]`，重启 shell 后应用菜单根菜单截图正常（`menu_icons.png`）。
- **系统更新**：`pacman -Qu` 已无待升级包；`OMARCHY_ALLOW_DIRECT_PACMAN=1 pacman -Syu --noconfirm yaru-icon-theme` 完成刷新，系统为最新。
- **foot 打字回显**：清理环境并用不含 GTK_IM_MODULE 的会话启动 fcitx5 后重新验证：foot 中键盘英文模式直接回显、拼音模式显示内联预编辑与候选条、空格提交中文（截图 `echo_py1.png / echo_py2.png`，提交后文本为“as你哈珀”）。之前异常来自混用 GTK_IM_MODULE 与 fcitx5 waylandim 的旧环境，移除后正常。
