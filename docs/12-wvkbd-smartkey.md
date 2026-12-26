# 12 · 屏幕键盘 wvkbd + fcitx5 触屏拼音 + 左侧「胶囊键」快捷键

> 对应「方案 B」：解决 OmaMobile/squeekboard 的两个核心痛点——**触屏打拼音没有候选**，以及 **6 寸屏太局促**；同时把手机左侧多余的 Smartisan 胶囊键变成键盘/输入法快捷键。

## 结果（真机验证）

- 左侧胶囊键（GPIO44，evdev **0x2fe**）：
  - **短按** = 显示 / 收起 wvkbd 屏幕键盘；
  - **长按约 1 秒** = 在 fcitx5 的 `pinyin` 与 `keyboard-us`（英文）之间切换。
- **触屏拼音可用**（用 wvkbd 点按 `nihao` → 出候选条 → 点「你好」上屏）：
  - GTK 应用（`GTK_IM_MODULE=fcitx5`，验证应用：GTK3 Entry）
  - foot 终端（text-input-v3，经 fcitx5 waylandim）
  - **OmaMobile 启动器搜索框**（quickshell Qt6，`QT_IM_MODULE=` → text-input-v3，经 fcitx5 waylandim）
- 不再启动 squeekboard；Hyprland 唯一的 `zwp_input_method_v2` 槽让给 fcitx5 waylandim。

## 原理：为什么之前不行，现在行

- squeekboard 作为「输入法」占用了 Hyprland 的 `zwp_input_method_manager_v2` 单槽 → fcitx5 的 waylandim 收到 `unavailable()`；而 squeekboard 打字是直接 `commit_string`，不经过按键事件 → fcitx5 拼音拿不到输入。
- **wvkbd（不带 `--auto`）** 走的是 `zwp_virtual_keyboard_v1`：它发送的是**键盘按键事件**，不占用输入法槽：
  - 对使用 IM 模块的应用（`GTK_IM_MODULE=fcitx5` / `QT_IM_MODULE=fcitx5`），按键进入 fcitx5 模块 → 出候选；
  - 停掉 squeekboard 后，fcitx5 waylandim 绑定到输入法槽，使用 text-input-v3 的应用（foot、OmaMobile/quickshell、`QT_IM_MODULE=` 空）的按键被 Hyprland 转给 fcitx5 → 同样出候选。
- 实测在三种客户端都通过（见上）。

## 安装 wvkbd（含底部留白补丁）

依赖（ALARM）：`gcc make pkgconf wayland wayland-protocols cairo pango libxkbcommon`（只需 `pkgconf` 即可构建；不装 `scdoc` 就先 `touch wvkbd.1`）。

```sh
git clone --depth 1 https://github.com/jjsullivan5196/wvkbd
cd wvkbd
git apply /path/to/osborn-mainline/patches/wvkbd-bottom-margin.patch
# 没有 scdoc 时：
command -v scdoc >/dev/null || touch wvkbd.1
make -j4                              # -> wvkbd-mobintl
install -m 755 wvkbd-mobintl /usr/local/bin/wvkbd-mobintl
```

**补丁作用**（`patches/wvkbd-bottom-margin.patch`，11 行）：新增 `--margin-bottom <px>`，通过 `zwlr_layer_surface_v1_set_margin()` 把键盘从屏幕底部抬高 N 个逻辑像素，并把 N 计入 exclusive zone。原因：全屏窗口里 fcitx5 classicui 的候选条会绘制在屏幕最底部，未打补丁时被 wvkbd 的 overlay 层盖住；留 54 逻辑像素（162 物理像素）后候选条正好露出在键盘下方（截图验证）。

启动参数：`wvkbd-mobintl -H 210 --margin-bottom 54 --hidden`
- `-H 210`：竖屏键盘高度 210 逻辑像素（scale 3 → 630 物理像素，6 行）；
- `--hidden`：开机先隐藏，由胶囊键按需弹出（`SIGUSR2` 显示、`SIGUSR1` 隐藏、`SIGRTMIN` 切换）。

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
- OmaMobile 的 `omamobile.keyboard` 插件/`omamobile-osk-guard` 仍存在，但 squeekboard 已不启动；`sm.puri.OSK0` 调用会无害失败。
- 缩放（scale 2.5×/2.25×）尚未尝试；改 `~/.config/hypr/monitors.lua` 或 `hyprctl keyword monitor` 即可实验，但 OmaMobile 布局按 360×720 设计，可能局促/错位。
- 想让拼音候选条固定在上方或调整候选字号：可调 fcitx5 classicui 主题/字号（`~/.config/fcitx5/conf/classicui.conf`）或修改 wvkbd `--fn` 字号。
