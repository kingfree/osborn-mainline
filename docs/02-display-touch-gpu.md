# 02 · 显示、触控、GPU

## 需要的模块（`/etc/modules-load.d/osborn.conf`，见 `files/systemd/osborn-modules-load.conf`）

```
gpio-shared-proxy
panel-synaptics-td4310
rmi_i2c
ath10k_snoc
msm
```

- **gpio-shared-proxy**：Linux 7.4 新 gpiolib-shared 会给共享 GPIO（面板和触控共用 reset GPIO53）创建 `gpiolib_shared.proxy.N`；不加载它，面板驱动会 `Failed to get reset-gpios`（EPROBE_DEFER），永远不 probe。
- **panel-synaptics-td4310**：DTS 面板节点 `compatible = "tianma,tl060fvms47-00"`（1080×2160@60，reset GPIO53、TE GPIO59，PM660L WLED 背光）。
- **rmi_i2c**：绑定 I²C 0x4b 的 Synaptics DSX（input 名 `Synaptics OSBORN`）。模块名是 `rmi_i2c` 不是 `rmi4_i2c`。
- **msm**：DRM（`/dev/dri/card0`、`renderD128`、`fb0`，DSI‑1 connected 1080×2160@60）。

## GPU（Adreno 512 / freedreno）

- 装 `linux-firmware-qcom`（提供 `a530_pm4.fw` / `a530_pfp.fw`，Mesa 26.3.3 的 FD512）。
- **zap shader**：需要 `/lib/firmware/qcom/sdm660/osborn/a512_zap.mbn`（约 17 KB）。原厂 system 分区 p43 的 `/etc/firmware/a512_zap.{mdt,b00,b01,b02}` 用 omamobile 的 squash_mdt 算法合成（本仓库不含该二进制，需从自己手机提取）。
- 验证：Hyprland 日志 `OpenGL ES 3.1 Mesa 26.3.3, Vendor: freedreno, Renderer: FD512`。

## 桌面会话

- 用户 `osborn`（uid 1001，组 `wheel,video,render,input,audio`，sudo NOPASSWD）；`getty@tty1` 自动登录（`files/systemd/getty-tty1-autologin.conf`）。
- `/home/osborn/.bash_profile`（`files/dotfiles/bash_profile`）：tty1 无 WAYLAND_DISPLAY 时导出中文 locale + fcitx5 环境变量并 `exec /usr/bin/start-hyprland`。
- 把 `/etc/skel/.` 拷进 `/home/osborn` 后用 `omamobile-setup-user` 生成 OmaMobile 配置：`~/.config/hypr/autostart.lua` 加 `omamobile-osk`（squeekboard）与 `fcitx5 -d`（`files/dotfiles/hypr-autostart.lua`），`~/.config/omarchy/plugins` 链接 `omamobile.*` 浅层插件。
- Omarchy 4.5.0 的配置是 Lua（`~/.config/hypr/*.lua`，Hyprland 0.57 配置格式）；显示 scale=3（1080×2160 → 逻辑 360×720）。
- 主题：`omarchy-theme-set catppuccin`（壁纸仍黑，未修）。
