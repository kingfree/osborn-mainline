# 05 · 中文环境：locale、字体、fcitx5、squeekboard

## Locale 与字体

```sh
# /etc/locale.gen: 取消注释 zh_CN.UTF-8 UTF-8 与 en_US.UTF-8 UTF-8
locale-gen
echo 'LANG=zh_CN.UTF-8' > /etc/locale.conf
pacman -S noto-fonts-cjk noto-fonts-emoji
fc-match sans-serif:lang=zh     # -> Noto Sans CJK SC
```

- `~/.config/omarchy/language` = `zh-CN`；`~/.config/uwsm/env.d/50-omarchy-language`。
- 终端 Foot 已验证 `中文测试：你好世界` 显示正常。
- Omarchy 通知/菜单/部分 GTK 应用已中文；**OmaMobile 自绘 QML 页面没有上游中文翻译**（仍英文）。

## fcitx5 拼音（GTK/Qt 应用内通过 IM 模块）

安装：`fcitx5 fcitx5-chinese-addons fcitx5-gtk fcitx5-qt fcitx5-configtool`

`~/.config/fcitx5/profile`（`files/dotfiles/fcitx5-profile`）：`DefaultIM=pinyin`，Items = `keyboard-us` + `pinyin`。

**之前不出候选的根因**：Omarchy 的输入法种子配置在 `~/.config/fcitx5/config` 写了 `[Behavior] ActiveByDefault=False`，fcitx5 虽然启动了但默认未激活，输入直接进应用。改成 `ActiveByDefault=True`（`files/dotfiles/fcitx5-config-notes.md`）后重启 fcitx5，默认就是 pinyin（`CurrentInputMethod=pinyin`，State=2）。

环境变量（`.bash_profile`，`files/dotfiles/bash_profile`）：`GTK_IM_MODULE=fcitx5`、`QT_IM_MODULE=fcitx5`、`SDL_IM_MODULE=fcitx5`、`XMODIFIERS=@im=fcitx`（fcitx5 的 GTK/Qt immodule 名为 `fcitx5`），`LANG=zh_CN.UTF-8`；自启在 `~/.config/hypr/autostart.lua` 加 `o.launch_on_start("fcitx5 -d")`。

验证（GTK3 Entry，`wtype "nihao"`）：候选条 `1.你好 2.👋 3.你毫 …`，按 `1`/`空格` 提交「你好」。

## 屏幕键盘 squeekboard 与输入法槽冲突

- OmaMobile 用 **squeekboard** 作为屏上键盘（`omamobile-osk` 自启）。ALARM 的 `squeekboard` 包缺布局数据与 `libbsd` 依赖：装 `libbsd`，把 OmaMobile 的 107 个布局 yaml 放到 `/usr/share/squeekboard/keyboards` 与 `~/.local/share/squeekboard/keyboards`。
- **Wi‑Fi 密码框无法输入 / OmaMobile 输入框不弹键盘的根因**：Omarchy 默认给 shell 设了 `QT_IM_MODULE=fcitx5`，Qt 应用走 fcitx5 DBus 模块就不会创建 Wayland text-input-v3，squeekboard 不知道要弹。修复：OmaMobile 启动脚本支持「只给 shell 用」的环境目录 `/usr/lib/omamobile/shell-env.d/*.conf`，放 `files/omamobile/50-qt-im-wayland.conf`：

  ```
  QT_IM_MODULE=
  ```

  重启 quickshell（`omarchy-restart-shell`）后，OmaMobile 输入框聚焦 → text-input-v3 → **squeekboard 自动弹出**，Wi‑Fi 密码等可正常输入。（实测连上 Wi‑Fi 并 ping/HTTP 通过。）
- **已知限制**：Hyprland 的 `zwp_input_method_manager_v2` 只有一个槽，squeekboard 占用后 fcitx5 的 waylandim 会收到 `unavailable()`，所以用 squeekboard 触摸打字时只有拉丁字符、**没有拼音候选**；fcitx5 拼音只在配置了 `GTK_IM_MODULE=fcitx5`/`QT_IM_MODULE=fcitx5` 的应用（GTK 应用、桌面 Qt 应用）里有效。要彻底解决需要换一个「发虚拟键盘按键事件」的 OSK（wvkbd/Tactus 类）并处理自动弹出。

## 备注

- `omarchy-provision-user` 在 `mise` 缺失时会中断（装 mise 后可重跑收尾）；`omarchy-language zh-CN` 因 sudoers 的 `!authenticate` 检查不匹配 NOPASSWD 会卡在 locale 生成——locale/fcitx 均手动配置。
