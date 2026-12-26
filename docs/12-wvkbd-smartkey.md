# 12 · 屏幕键盘 wvkbd + fcitx5 触屏拼音 + 左侧「胶囊键」快捷键

> **已更新（2026-12-26）**：wvkbd 已停用，屏幕键盘改为 aarch64 移植的 omarchy-osk，左侧胶囊键快捷键已交给 omarchy-osk；本文档保留作 wvkbd 阶段记录与回退参考，当前方案见 `docs/15-omarchy-osk.md`。

> 对应「方案 B」：解决 OmaMobile/squeekboard 的两个核心痛点——**触屏打拼音没有候选**，以及 **6 寸屏太局促**；同时把手机左侧多余的 Smartisan 胶囊键变成键盘/输入法快捷键，并把 wvkbd 改成适合「日常小电脑」使用的桌面键盘（Super/Alt/Fn 键、空格拖动、旋转键）。

## 结果（真机验证）

- 左侧胶囊键（GPIO44，evdev **0x2fe**）：
  - **短按** = 显示 / 收起 wvkbd 屏幕键盘；
  - **长按约 1 秒** = 在 fcitx5 的 `pinyin` 与 `keyboard-us`（英文）之间切换。
- **触屏拼音可用**（用 wvkbd 点按 `nihao` → 出候选条 → 点「你好」上屏）：
  - GTK 应用（`GTK_IM_MODULE=fcitx5`，验证应用：GTK3 Entry）
  - foot 终端（text-input-v3，经 fcitx5 waylandim）
  - **OmaMobile 启动器搜索框**（quickshell Qt6，`QT_IM_MODULE=` → text-input-v3，经 fcitx5 waylandim）
- 不再启动 squeekboard；Hyprland 唯一的 `zwp_input_method_v2` 槽让给 fcitx5 waylandim。
- **桌面化键位**（`patches/wvkbd-osborn-keyboard.patch`）：
  - 竖屏主层 6 行：`Esc Ctr Alt Sup ↑ ↓ ← → Tab` 为第 0 行，数字行/qwerty/asdf（带 pad）/Shift+zxcvbnm+⌫，底行 `⌨ Fn , Space . Enter`；
  - `Fn` 层 4 行：`F1–F12、Prt、Ins、Home、End、PgUp、PgDn、Del、Ctr、Alt、Sup、↻（旋转）、Abc（返回）` + 空格/Enter/⌫；
  - 横屏主层 4 行（`-L` 默认 120 逻辑像素高）：加入 `↑ ↓ ← → Tab`，底行 `Fn Ctr Alt Sup ↻ , Space Enter`；
  - **空格拖动**：按住空格键移动 ≥10 物理像素即进入拖动，键盘变为 floating（`anchor=bottom|left`、固定宽度、`exclusive_zone=-1`、用 margin 定位）；空格短按仍正常输入空格；
  - **旋转键 `↻`**（Command 键类型，`fork/execl /bin/sh -c <shift_label>`）：横竖屏主层和 Fn 层都有，点按执行 `/usr/local/bin/osborn-rotate toggle`，实时切换横竖屏并持久化到 `~/.config/hypr/monitors.lua`，wvkbd 自动随输出旋转重新 `configure` 并切换竖/横布局。

## 原理：为什么之前不行，现在行

- squeekboard 作为「输入法」占用了 Hyprland 的 `zwp_input_method_manager_v2` 单槽 → fcitx5 的 waylandim 收到 `unavailable()`；而 squeekboard 打字是直接 `commit_string`，不经过按键事件 → fcitx5 拼音拿不到输入。
- **wvkbd（不带 `--auto`）** 走的是 `zwp_virtual_keyboard_v1`：它发送的是**键盘按键事件**，不占用输入法槽：
  - 对使用 IM 模块的应用（`GTK_IM_MODULE=fcitx5` / `QT_IM_MODULE=fcitx5`），按键进入 fcitx5 模块 → 出候选；
  - 停掉 squeekboard 后，fcitx5 waylandim 绑定到输入法槽，使用 text-input-v3 的应用（foot、OmaMobile/quickshell、`QT_IM_MODULE=` 空）的按键被 Hyprland 转给 fcitx5 → 同样出候选。
- 实测在三种客户端都通过（见上）。

## 安装 wvkbd（osborn 增强补丁）

依赖（ALARM）：`gcc make pkgconf wayland wayland-protocols cairo pango libxkbcommon`（只需 `pkgconf` 即可构建；不装 `scdoc` 就先 `touch wvkbd.1`）。

```sh
git clone --depth 1 https://github.com/jjsullivan5196/wvkbd
cd wvkbd
git apply /path/to/osborn-mainline/patches/wvkbd-osborn-keyboard.patch
# 没有 scdoc 时：
command -v scdoc >/dev/null || touch wvkbd.1
make -j4                              # -> wvkbd-mobintl
install -m 755 wvkbd-mobintl /usr/local/bin/wvkbd-mobintl
```

**补丁作用**（`patches/wvkbd-osborn-keyboard.patch`，同时包含早期 11 行的 `--margin-bottom` 改动）：

- `--margin-bottom <px>`：通过 `zwlr_layer_surface_v1_set_margin()` 把键盘从屏幕底部抬高 N 个逻辑像素，并把 N 计入 exclusive zone。全屏窗口里 fcitx5 classicui 候选条会绘制在屏幕最底部，未打补丁时被 wvkbd 的 overlay 层盖住；留 54 逻辑像素（162 物理像素）后候选条正好露出在键盘下方（截图验证）。
- `layout.mobintl.h` / `keyboard.c` / `keyboard.h`：新增 `Command` 键类型（执行 `shift_label` 中的 shell 命令），重写竖屏 `keys_full`、横屏 `keys_landscape`，新增 `keys_fn` 层与 `layouts[Fn]`。
- `main.c`：空格键拖动（`drag_begin/drag_move/drag_finish/drag_apply`）以及 rotate 键触发的重新 configure/布局切换配合。
- `drw.c`（Hyprland 下布局重绘不刷新修复）：
  - 不再在 `wl_buffer.release` 回调里写 `ds->released = true`（该标志在 `drwsurf_flip()` 里表示“已有帧在途”；被 release 事件置位后每次绘制都复用同一块已 attach 的 buffer，而 Hyprland 不会为“重新 attach 同一个 wl_buffer”重新上传 shm 内容，导致 Fn/Abc 整屏布局切换不刷新）；
  - 帧回调里改用 `wl_surface_damage_buffer(0, 0, ds->width, ds->height)` 全缓冲 damage（buffer 坐标，适配 scale≠1）；
  - 帧回调 attach 前 `nanosleep(20ms)`：实测在 Hyprland 下帧回调内立即 attach/commit 偶发不刷新；加 20ms 后竖/横屏的 Fn 切换、Abc 返回、旋转后重绘均稳定刷新（已截图验证多轮 Fn↔Abc 切换）。
- 之前的独立 `patches/wvkbd-bottom-margin.patch` 仍保留，新的合并补丁已包含它。

启动参数：`wvkbd-mobintl -H 210 --margin-bottom 54 --hidden`（landscape 高度用默认 120，自动从 1080 宽切换为 4 行横屏布局）
- `-H 210`：竖屏键盘高度 210 逻辑像素（scale 2 → 420 物理像素；6 行按键每行约 30 逻辑像素 + 30 逻辑像素底部留白用于候选条）；
- `--hidden`：开机先隐藏，由胶囊键按需弹出（`SIGUSR2` 显示、`SIGUSR1` 隐藏、`SIGRTMIN` 切换）。

## 旋转（横竖屏）

`/usr/local/bin/osborn-rotate`（`files/bin/osborn-rotate`）：

```sh
osborn-rotate toggle      # 竖屏 <-> 横屏（90°，transform=1）
osborn-rotate portrait    # 回竖屏（transform=0）
osborn-rotate landscape   # 横屏（transform=1）
osborn-rotate left|right  # 270°/90°
osborn-rotate status      # 打印当前 transform
```

- 通过 python 重写 `~/.config/hypr/monitors.lua` 第 8 行 `hl.monitor({ output = "", mode = "preferred", position = "auto", scale = omarchy_monitor_scale ..., transform = N })`，再以 osborn 身份 `hyprctl reload` 生效；跨会话持久。
- 逻辑尺寸：scale=2 时竖屏 540×1080、横屏 1080×540；wvkbd 收到新的 output 尺寸后自动按 landscape 层重建（layer 由 `0 816 540 210` 变为 `0 366 1080 120`）。
- 键盘上的入口：竖屏 Fn 层（`Fn → ↻`）与横屏主层底行的 `↻` 键。
- 修复记录：旧脚本在 `}` 后追加 transform 造成 Lua 语法错误（Hyprland 弹 “Your config has errors”）；现已改为在 `hl.monitor({...})` 表内（`scale = ...` 后）插入/移除 `transform = N`，并自动清理历史坏行。

## 停用 squeekboard、让 fcitx5 接管输入法槽

1. `~/.config/hypr/autostart.lua`（见 `files/dotfiles/hypr-autostart.lua`）：删掉原来的
   `o.launch_on_start("sh -c 'command -v omamobile-osk >/dev/null && exec omamobile-osk; exec squeekboard'")`，
   换成
   ```lua
   o.launch_on_start("sh -c 'exec /usr/local/bin/wvkbd-mobintl -H 210 --margin-bottom 54 --hidden'")
   o.launch_on_start("fcitx5 -d")
   ```
2. 当前会话手动：`pkill -x squeekboard`；然后重启 fcitx5（**必须在 squeekboard 退出之后启动**，这样 waylandim 才能抢到输入法槽）：
   ```sh
   pkill -x fcitx5
   runuser -u osborn -- env HOME=/home/osborn LANG=zh_CN.UTF-8 XDG_RUNTIME_DIR=/run/user/1001 \
     WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus \
     setsid fcitx5 -d > /tmp/fcitx5.log 2>&1 < /dev/null &
   ```
3. fcitx5 配置保持原样：`ActiveByDefault=True`、`DefaultIM=pinyin`（见 `docs/05`）。`/usr/lib/omamobile/shell-env.d/50-qt-im-wayland.conf` 保留（`QT_IM_MODULE=`），OmaMobile 输入框走 text-input-v3 → fcitx5 waylandim 即可出拼音。

## 左侧胶囊键（Smart key）守护进程

- 设备树：`key-smart { gpios = <&tlmm 44 GPIO_ACTIVE_LOW>; linux,code = <0x2fe>; }`（与 Vol Down 一起挂在 `gpio-keys`：`/dev/input/event2`）。
- `/usr/local/bin/osborn-smartkey`（`files/bin/osborn-smartkey`，Python3）：自动找 `device/name == "gpio-keys"` 的 event 设备，读 24 字节 `input_event`，监听 `EV_KEY(1)` 且 `code==0x2fe`：
  - 按下记录时间，松开时 `held < 0.7s` → 短按，否则长按；
  - 短按：以 `runuser -u osborn` 执行 `pkill -RTMIN -x wvkbd-mobintl`；若 wvkbd 没在运行则用 `setsid wvkbd-mobintl -H 210 --margin-bottom 54` 启动；
  - 长按：`cur=$(fcitx5-remote -n); [ "$cur" = pinyin ] && fcitx5-remote -s keyboard-us || fcitx5-remote -s pinyin`（在拼音与英文键盘之间切换，保持 fcitx5 激活；这样英文模式下按键直接进应用）。
- `/etc/systemd/system/osborn-smartkey.service`（`files/systemd/osborn-smartkey.service`）：`ExecStart=/usr/bin/python3 /usr/local/bin/osborn-smartkey`，`Restart=always`，`systemctl enable --now osborn-smartkey`。
- 验证：`journalctl -u osborn-smartkey` 会打印 `short press -> toggle wvkbd` / `long press -> toggle fcitx5 input method`（实测短按、长按日志均正常）。

## 已知限制 / 可继续做的事

- 键盘不再自动弹出（由胶囊键手动开关）；触摸输入框时不会自动弹键盘。
- 候选条位置由 fcitx5 按光标位置/窗口决定：小窗口里会出现在输入框附近，全屏窗口里在屏幕底部（靠 `--margin-bottom 54` 露出）；如换主题或改字号需微调该值。
- **拖动**：竖屏键盘宽度 540 = 全屏宽，故水平方向被 clamp 在 0（只能上下拖）；横屏 1080 宽同理只能上下拖。若要横向可拖，给 wvkbd 加 `-w <窄宽度>`（custom_width）或做九宫格/双指拖动优化（当前实现用单指按住空格拖动）。
- **Fcitx5 候选条与键盘重叠**：目前候选条位于屏幕底部 54 逻辑像素的留白区，使用 classicui 默认主题；如换主题/放大字号需相应增大 `--margin-bottom`。
- **Fcitx5 长按菜单**：wvkbd 未做长按弹出符号/成对括号（原版 Compose 键被 Fn 取代，符号仍可通过 Shift 后的数字行和标点键输入；成对括号/引号输入可在后续把 Compose 加进 Fn 层）。
- **API/布局细节**：wvkbd 每行高度 = 210/7? 实测绘制为 6 行×30 逻辑像素（底部留 30 逻辑像素给候选条），Fn 层 4 行×42；改动 `-H` 时各层行高会自动重算。
- OmaMobile 的 `omamobile.keyboard` 插件/`omamobile-osk-guard` 仍存在，但 squeekboard 已不启动；`sm.puri.OSK0` 调用会无害失败。
- 缩放（scale 2.5×/2.25×）尚未尝试；改 `~/.config/hypr/monitors.lua` 或 `hyprctl keyword monitor` 即可实验。
- 想让拼音候选条固定在上方或调整候选字号：可调 fcitx5 classicui 主题/字号（`~/.config/fcitx5/conf/classicui.conf`）或修改 wvkbd `--fn` 字号。
- 更好用的屏幕键盘调研见 `research/screen-keyboard-research.md`：结论是继续基于 wvkbd 自改（先变基上游 v0.21.1），移植 wvkbd-ipad 的空格触控板/长按/浮动拖动与 wvkbd-touch-drag 的拖动柄/缩放；中期关注 omarchy-osk（Rust，目前仅 x86_64）的 fcitx5 D-Bus 自动弹收思路。
