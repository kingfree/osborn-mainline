# 16 · 桌面常驻内存瘦身（2026-12-27）

起因：内核卡死由「内存压力 + 活动桌面/msm」触发（见 `research/kernel-hang-fix-results.md` 第 7 节），
把桌面常驻内存压低可同时降低触发概率。改动脚本与备份说明见 `files/omarchy/slim/README.md`
（`apply-slim.sh` 可复现）。

## 实测（PSS，osborn 用户进程合计）

| 项目 | 之前 | 之后 |
| --- | --- | --- |
| 用户进程 PSS 合计 | ~1186 MB | ~1010–1030 MB |
| quickshell（omarchy shell） | 436–472 MB | ~440 MB（开机）/ ~520 MB（稳定后） |
| quickshell（涟漪 overlay） | 144 MB | 移除 → 原生 `osborn-ripple` PSS ~1–10 MB |
| xdg-desktop-portal-gnome | 40 MB | 移除（FileChooser 走 gtk portal） |
| Xwayland | 36 MB | 移除（`hyprland.lua` 设 `xwayland.enabled=false`） |
| journalctl（omarchy-crash-watch） | 38 MB | 移除（mask user unit） |
| Hyprland | 130 MB | ~130–142 MB |
| fcitx5 | 80 MB | ~80–88 MB |
| wireplumber | 34 MB | ~35 MB |
| indicator.py（输入法指示） | 26 MB | 26 MB（未动；要再省可移除 keyboard-layout 组件） |
| portals（gtk + hyprland + 主 + document） | ~64 MB（不含 gnome） | ~79 MB |

## 改动清单

1. `~/.config/xdg-desktop-portal/hyprland-portals.conf`：`FileChooser=gnome;gtk` → `FileChooser=gtk`，停用 `xdg-desktop-portal-gnome`。
2. 原生涟漪客户端 `/usr/local/bin/osborn-ripple`（源码 `files/omarchy/touch-feedback/ripple/`），`autostart.lua` 改为启动它；
   旧的 `~/.local/share/osborn-touch/shell.qml` 与 `/usr/local/bin/osborn-touchd` 保留作回退。
3. `/usr/share/omarchy/bin/omarchy-launch-shell` 的 quickshell 环境加 `MALLOC_ARENA_MAX=2`（备份 `*.orig-osborn`）；
   `~/.config/omarchy/shell.json` 去掉 `omarchy.system-update`、`omarchy.agents` 两个 bar 插件（备份 `*.bak-osborn`）。
4. `~/.config/hypr/hyprland.lua` 末尾加 `hl.config({ xwayland = { enabled = false } })`（无 X11 程序时）。
5. `systemctl --user mask omarchy-crash-watch.service`（去掉常驻 `journalctl -f -o json`）。

## 进一步可省（未做）

- 去掉 bar 的 `omarchy.keyboard-layout` 组件（连带不启动 `indicator.py`，约 −24 MB，但失去「拼/EN」指示与点击切换）。
- gvfsd + gvfsd-fuse（~22 MB，文件选择器回收站/网络位置需要）、at-spi-bus-launcher（~11 MB，无障碍）。
- omarchy shell 本体 ~440–520 MB 是 Qt6/QML/Quickshell 运行时 + 场景缓存（30 线程、~270 MB 匿名堆），
  可选项是换 waybar + fuzzel（约 30–60 MB）但丢掉 Omarchy 面板/快捷键集成。
