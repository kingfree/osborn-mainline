# 13 · 去掉 OmaMobile，只保留纯 Omarchy 桌面

> 目标：不再使用 OmaMobile Shell（手机化启动器/快捷设置/手势等），保留 **Omarchy 4.5.0 桌面**（Hyprland + quickshell Omarchy shell + bar/dock/menu/notifications），并把显示缩放改成更适合 6 寸屏的 2×（540×1080 逻辑像素）。本仓库的 wvkbd + fcitx5 + 左侧胶囊键快捷键继续可用。

## 实际改动（手机侧）

1. **恢复 Omarchy 默认 shell 配置**：把 Omarchy 安装时的 `/etc/skel/.config/omarchy/shell.json` 拷回 `~/.config/omarchy/shell.json`（默认 Omarchy bar：workspaces / clock / indicators / tray / network / audio …；插件为 Omarchy 自带插件），并设：
   `"idle": { "screensaver": 0, "lock": 0 }`（**关掉自动屏保/自动锁屏**，避免无物理键盘时被锁在屏外；需要时可自行改回 150/300）。
2. **移除 OmaMobile shell 插件**：`~/.config/omarchy/plugins/omamobile.*` 全部移到 `~/omamobile-disabled/plugins/`。
3. **Hyprland 配置**：
   - `~/.config/hypr/looknfeel.lua` 恢复 `/etc/skel` 默认（去掉 `dofile("/usr/share/omamobile/shell/hypr/phone.lua")` 以及 `cursor.invisible = true` 的 OmaMobile 行）；
   - `~/.config/hypr/monitors.lua`：`omarchy_monitor_scale = 2`、`omarchy_gdk_scale = 2`（原 OmaMobile 为 3× → 360×720）；
   - `~/.config/hypr/autostart.lua` 保持我们的两条：`wvkbd-mobintl -H 210 --margin-bottom 54 --hidden` 与 `fcitx5 -d`。
4. **禁用 OmaMobile 用户服务**（`systemctl --user disable --now` 后 `mask`）：
   `omamobile-doubletap`、`omamobile-osk-guard`、`omamobile-portal-access`、`omamobile-sleepd`、`omamobile-setup-user`、`omamobile-weather.timer`、`omamobile-weather`、`omatel-agent`。
5. **桌面 portal 恢复系统默认**：把 omamobile-shell 放的 `/etc/xdg/xdg-desktop-portal/hyprland-portals.conf` 移到 `~/omamobile-disabled/`（Access/FileChooser 回到 hyprland/gtk 默认后端）。
6. **壁纸修复**：安装 `qt6-imageformats`（6.12.1-2）。之前 Omarchy 背景/锁屏报 `Error decoding … 1-totoro.webp: Unsupported image format` 导致壁纸黑屏；装上 Qt 的 webp 插件后主题壁纸正常显示。
7. **保留的 Omarchy 组件**：`omarchy 4.5.0-3`、`omarchy-settings`、`omarchy-themes-intros`、`quickshell`（启动 `-p /usr/share/omarchy/shell`）；Omarchy shell 自带的 bar/dock/menu/notifications/lock 等插件工作正常，触摸可直接点 bar 图标打开 Omarchy 面板（实测点网络图标弹出 Omarchy 网络面板，显示连接/延迟/DNS 设置）。
8. **OmaMobile 软件包未卸载**（保留以便回退）：`omamobile-shell/apps/settings/owl-widgets/omarchy` 仍在磁盘上，但不自启、不加载。

## 验证（截图）

- layer 列表只剩：`omarchy-background`、`omarchy-bar`、`omarchy-dock`、`omarchy-notifications`（以及隐藏时的 `wvkbd`）；不再有 `omamobile-home/launcher/bar/quicksettings/back` 等。
- 进程：只剩 Hyprland、quickshell(Omarchy)、fcitx5、wvkbd（隐藏/按需）；无 omamobile/omatel 进程；用户服务无 failed。
- 画面：Omarchy 顶栏（工作区 1–5、时钟、托盘、键盘布局、网络、音量、电池）+ Totoro 主题壁纸；wvkbd 在 540 宽下按键更大、位置合适（`-H 210` 逻辑 = 420 物理像素高）。
- `wvkbd`、fcitx5、`osborn-smartkey`、NetworkManager、bluetooth 均 active。

## 回退 / 备份

手机上备份：
- `/home/osborn/backup-omamobile-20261226.tgz`（`.config/{hypr,omarchy,omamobile,systemd,waybar,uwsm}`）
- `/home/osborn/omamobile-disabled/`（插件软链 & 原 `hyprland-portals.conf`）
- `/tmp/etc-omamobile-backup.tgz`（原 portal 配置）
- 取消 mask 并恢复备份即可回到 OmaMobile；或直接重新运行 `omamobile-setup-user`。

## 使用提示

- 纯 Omarchy 是键鼠优先的桌面，手机触屏上：
  - 左侧胶囊键短按开/关 wvkbd 键盘；长按切中英文；
  - 顶栏/面板可触摸点击；没有 OmaMobile 的手势与启动器（可触摸 Omarchy dock 或使用 Omarchy menu 的触摸入口）。
- 缩放 2×（540×1080 逻辑像素）下 Omarchy bar 内容略多但可显示全部图标；如觉得小可调 `monitors.lua` 的 scale（需重启会话）并同步调整 wvkbd 的 `-H`/`--margin-bottom`（scale=2 时 210/54 逻辑像素对应物理约 420/108 像素）。
- 自动锁屏已关闭；如启用，注意锁屏界面没有自动弹出的 OSK（wvkbd 快捷键仍可手动调出，但需确认锁屏层在其之上）。
