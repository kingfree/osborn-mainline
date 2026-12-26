# omarchy-osk 移植到 Smartisan Nut Pro 2（osborn，aarch64）报告

> 日期：2026-12-26　上游：https://github.com/wouter-leistra/omarchy-osk v0.1.3（commit `30bf432`，GPL-3.0-only）
> 设备：Smartisan Nut Pro 2（SDM660，aarch64，4GB），Arch Linux ARM + Hyprland 0.57.2 + Omarchy 4.5.0-3，DSI-1 1080×2160 @ 2x（逻辑 540×1080 竖屏 / 1080×540 横屏）
> 结论（速览）：**可用**。aarch64 交叉编译无需改任何 Rust 源码；已作为独立程序安装在手机 `/opt/omarchy-osk`（`/usr/local/bin` 软链）。默认启动方式 **不占用 `zwp_input_method_v2`**，与 fcitx5 拼音共存（真机实测英文上屏、拼音预编辑+候选+提交中文均正常）；自动弹收守护进程（fcitx5 VirtualKeyboard D-Bus 前端）为可选组件。未改动现有 wvkbd / fcitx5 / autostart 配置。

---

## 1. 上游分析

### 1.1 取输入 / 上屏方式

| 项 | 实现 |
|---|---|
| 窗口层 | `zwlr_layer_shell_v1`（默认 Overlay 层，namespace `omarchy-osk`，独占区 `exclusive_zone = 键盘高度`，`keyboard_interactivity = None`；`--non-exclusive` 可取消独占） |
| 按键上屏 | `zwp_virtual_keyboard_manager_v1 / zwp_virtual_keyboard_v1`（与 wvkbd 完全相同的路径：自己编译 xkb 键表 + 上传 keymap，按键走 `key()/modifiers()` 事件）。不是 uinput，也不是 input-method 提交字符串 |
| 焦点自动弹收 | **可选** `--auto`：绑定 `zwp_input_method_v2`，靠 Activate/Deactivate 显隐。**默认关闭**（`im_auto=false`），不带 `--auto` 时根本不绑定 `zwp_input_method_manager_v2`，因此**不会抢 fcitx5 的 input-method 槽** |
| 实际用的自动弹收 | `bin/omarchy-osk-autoshow`（Python + Gio/GLib）：作为 fcitx5 的 VirtualKeyboard **前端**，own 总线名 `org.fcitx.Fcitx5.VirtualKeyboard`，导出 `/org/fcitx/virtualkeyboard/impanel`（`org.fcitx.Fcitx5.VirtualKeyboard1`）接收 fcitx5 的 `ShowVirtualKeyboard/HideVirtualKeyboard` 请求 → 给 `omarchy-oskd` 发 `SIGUSR2`(显示)/`SIGUSR1`(隐藏)；同时调 fcitx5 的 `org.fcitx.Fcitx.VirtualKeyboard1`（`/virtualkeyboard`）`ShowVirtualKeyboard` 让 fcitx5 进入“屏幕键盘模式”。omarchy-oskd 每次打字会 touch `$XDG_RUNTIME_DIR/omarchy-osk-typed`，autoshow 在 1 秒内忽略 fcitx5 的 hide 回声，并在停手 300ms 后重新 `ShowVirtualKeyboard` |
| 弹窗 | 按键放大预览用 `xdg_popup`（需 `xdg_wm_base`）；光标/候选等全由 fcitx5 自己画，omarchy-osk 不嵌入 fcitx5 候选条 |
| 缩放 | `wl_surface.preferred_buffer_scale` + `wp_fractional_scale_v1` + `wp_viewporter`（Hyprland 下 2x 整数缩放走 buffer_scale=2） |
| 词库/滑行 | 内置英文/芬兰语/瑞典语词表（`dict/`，FrequencyWords CC BY-SA 4.0）；`--langs` 选语言布局（HeliBoard 数据），`--dict` 载入词表后启用滑行/候选条 |

### 1.2 依赖

- **Rust crates**（Cargo.toml）：`wayland-client 0.31`、`wayland-protocols 0.32`（client+staging+unstable）、`wayland-protocols-wlr 0.3`、`wayland-protocols-misc 0.3`、`xkbcommon 0.9`（default-features=false，链系统 libxkbcommon）、`cairo-rs 0.22`（png）、`pango 0.22`、`pangocairo 0.22`、`libc 0.2`。**没有 GTK / Qt / dconf / Omarchy 专属 Rust 依赖**，无架构相关汇编或 C 代码。
- **运行时 ELF NEEDED**：`libpangocairo-1.0.so.0`、`libpango-1.0.so.0`、`libcairo.so.2`、`libgobject-2.0.so.0`、`libxkbcommon.so.0`、`libgcc_s.so.1`、`libm.so.6`、`libc.so.6`（无 RPATH）。
- **符号版本要求**：最高 `GLIBC_2.35`；AArch64 无 GLIBCXX 依赖。
- **手机现有库**（满足）：glibc 2.43、pango 1.59.0、cairo 1.18.6、libxkbcommon 1.13.3、glib2 2.90.3。
- **脚本依赖**：`bin/omarchy-osk` 用 `hyprctl`、`jq`、`awk`、`sed`、`omarchy font current`（手机都有）；autoshow 用 `/usr/bin/python3` + `gi`（手机 python-gobject 3.58.2，已实测可 import Gio/GLib）。

### 1.3 上游里与 x86_64/平板绑定的部分（需要绕开的）

1. `install.sh`：硬检查 `uname -m == x86_64` 且只挑 x86_64 发布包、按 Omarchy 版本打 menu/theme/lock 补丁 → **不使用**，改写独立安装脚本。
2. `bin/omarchy-osk` 启动器：按 Surface Pro 3（2160×1440 逻辑）设计——`-H`/`-L` 传同一个 `OSK_HEIGHT_RATIO`(0.40)，横屏时高度只有竖屏的一半，字号按竖屏行高算；
3. 数据目录默认 `~/.local/share/omarchy-osk`，无内嵌数据；
4. `omarchy-osk-setup / -plugins / -lock / -boot-look` 等 Omarchy 插件补丁、锁屏、initramfs 功能——本移植**全部不用**（手机是 Omarchy 4.5.0 配置层，补丁按 4.0.5 写，不兼容也不必要）。

---

## 2. aarch64 交叉编译（WSL Ubuntu-26.04）

**Rust 源码零改动**，直接交叉编译成功。步骤：

```bash
# 1) 目标标准库（官方源慢，用 USTC 镜像）
export RUSTUP_DIST_SERVER=https://mirrors.ustc.edu.cn/rust-static
rustup target add aarch64-unknown-linux-gnu

# 2) 系统库 arm64 开发包（Ubuntu ports 多架构）
sudo dpkg --add-architecture arm64
# /etc/apt/sources.list.d/ubuntu-ports.sources: URIs http://mirrors.ustc.edu.cn/ubuntu-ports/,
#   Suites resolute resolute-updates resolute-security, Components main universe, Architectures arm64
sudo apt-get update
sudo apt-get install -y pkg-config libxkbcommon-dev:arm64 libcairo2-dev:arm64 \
  libpango1.0-dev:arm64 libglib2.0-dev:arm64

# 3) 构建
git clone https://github.com/wouter-leistra/omarchy-osk.git ~/src/omarchy-osk   # HEAD 30bf432 = v0.1.3
cd ~/src/omarchy-osk
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
export RUSTFLAGS="-C link-arg=-Wl,-rpath-link,/usr/lib/aarch64-linux-gnu"
cargo build --release --target aarch64-unknown-linux-gnu --bin omarchy-oskd
aarch64-linux-gnu-strip -o omarchy-oskd target/aarch64-unknown-linux-gnu/release/omarchy-oskd
```

- 结果：`ELF 64-bit LSB pie executable, ARM aarch64, dynamically linked, interpreter /lib/ld-linux-aarch64.so.1`，未 strip 1,254,168 字节，stripped **922,536 字节**，SHA-256 `142bcc3ce11bc58879805568211eaa3bd1b199aa6ecb94c586818fcdb0b42608`。
- 本机构建 25 秒；crates 来自 crates.io，无 vendored C。

### 2.1 改动清单（补丁 `patches/omarchy-osk-aarch64-osborn.patch`）

| 文件 | 改动 |
|---|---|
| `bin/omarchy-osk` | ① 竖屏/横屏高度比例分开：`OSK_HEIGHT_RATIO`（默认 0.34，竖屏长边 1080 → 367 逻辑 px）、`OSK_LANDSCAPE_HEIGHT_RATIO`（默认 0.50，横屏短边 540 → 270 逻辑 px）；`-H 竖屏高 -L 横屏高` 分别传入。② 字号取两方向行高的较小值 `0.24*min(row_p,row_l)`（367/4.7=78；270/4.7=57 → 字号 13），圆角按竖屏行高 `0.12`。③ 数据目录默认 `/opt/omarchy-osk/data`（`OSK_DATA` 可覆盖）。其余主题取色、xkb 读取逻辑不变 |
| `port/install-aarch64.sh` | 新：把树装到 `/opt/omarchy-osk`，`/usr/local/bin` 建 5 个软链（`omarchy-oskd/omarchy-osk/omarchy-osk-autoshow/omarchy-osk-toggle/omarchy-osk-restart`），给 osborn 写默认 config（已存在不覆盖），装一份**未启用**的 `/etc/systemd/user/omarchy-osk-autoshow.service` |
| `port/uninstall-aarch64.sh` | 新：卸载（`--purge` 连 config 一起删） |
| `port/config.example` | 新：本机默认配置（无行内注释，因 autoshow 用简单的 `key=value` 解析） |
| `port/omarchy-osk-autoshow.service` | 新：autoshow 的 user unit 模板（只安装不 enable） |
| `port/README.md`、`port/VERSION` | 说明与版本标记 |

Rust 源码（`src/**`）、`Cargo.toml/lock`、`data/`、`dict/`：**0 改动**。

---

## 3. 手机上安装布局

```
/opt/omarchy-osk/
  bin/omarchy-oskd            aarch64 stripped 二进制 (922,536 B)
  bin/omarchy-osk             适配后的启动器（配色/尺寸/xkb/语言→exec omarchy-oskd）
  bin/omarchy-osk-autoshow    自动弹收守护进程（Python，未常驻）
  bin/omarchy-osk-toggle / omarchy-osk-restart
  data/{layouts,locales,languages.txt,popups.txt,dict/}   上游数据（约 2.7 MB）
  port/  patches/  README.md LICENSE COPYING CHANGELOG.md
/usr/local/bin/omarchy-osk -> /opt/omarchy-osk/bin/omarchy-osk
 /usr/local/bin/omarchy-oskd, omarchy-osk-autoshow, omarchy-osk-toggle, omarchy-osk-restart 同上
/home/osborn/.config/omarchy-osk/config   （默认配置，见下）
/etc/systemd/user/omarchy-osk-autoshow.service （装了但未 enable）
```

默认 `~/.config/omarchy-osk/config`：

```sh
OSK_LANGS="en"
OSK_HEIGHT_RATIO="0.34"
OSK_LANDSCAPE_HEIGHT_RATIO="0.50"
OSK_AUTOSHOW="always"
OSK_COVER_NAME="Type Cover Keyboard"
# OSK_XKB 不设 = 读 Hyprland input:kb_layout（本机 us）
```

**未改动**：`/usr/local/bin/wvkbd-mobintl`、`/usr/local/bin/osborn-smartkey`、`osborn-smartkey.service`、`~/.config/hypr/autostart.lua`、`~/.config/hypr/monitors.lua`、fcitx5 配置、autostart、quickshell。

---

## 4. 与 fcitx5 的共存关系（重点）

1. **协议层不冲突**：omarchy-oskd 默认（不带 `--auto`）只创建 `zwp_virtual_keyboard_v1`，**不绑定 `zwp_input_method_manager_v2`**。fcitx5 的 waylandim 独占 input-method-v2 槽。所以 **不要给 omarchy-oskd 加 `--auto`**，即可与 fcitx5 拼音并存；按键与 wvkbd 一样经 virtual-keyboard 进入合成器，再由 fcitx5 的 grab keyboard 接走并提交中文。滑行/候选/自动大写只服务 omarchy-osk 自己的拉丁词库，不替代中文输入法，fcitx5 候选条仍由 fcitx5 自己画（在 foot 里是光标下方的浮窗，实测正常）。
2. **autoshow 不抢 input-method**：它只是 fcitx5 VirtualKeyboard 的 D-Bus 前端（own `org.fcitx.Fcitx5.VirtualKeyboard`）+ 调用 fcitx5 的 `/virtualkeyboard` Show/Hide。fcitx5 继续拥有 input-method。实测手机上的 fcitx5 确实在启动时调用了前端（日志 `fcitx5: ShowVirtualKeyboard` / `HideVirtualKeyboard`），总线名被 autoshow 正常持有（`org.fcitx.Fcitx5.VirtualKeyboard  pid omarchy-osk-aut`）。
3. **已知注意点**：进入 fcitx5 “屏幕键盘模式”（`ShowVirtualKeyboard`）后，fcitx5 的候选窗/预编辑行为在中文模式下实测正常（见 5.3）；但它会把“虚拟键盘打出的键”当成物理键盘事件而请求 hide，autoshow 用 `omarchy-osk-typed` 文件 mtime + 1 秒窗口忽略回声、停手后 300ms 再 re-assert `ShowVirtualKeyboard`。该机制在手机上的完整表现见 5.4（含实测到的局限）。
4. **二选一的风险**：如果手动给 omarchy-oskd 加 `--auto`，它会绑定 input-method-v2，可能与 fcitx5 抢槽（fcitx5 先占则 omarchy 拿不到，反之拼音失效）。**启动命令里不要加 `--auto`**。
5. **与 wvkbd 同时运行**：两者都只是 virtual-keyboard，可同时存在，但谁可见谁吃触摸；两者都用独占区时 Hyprland 会把后请求的挤压（实测同时显示时 wvkbd 被压成 120 逻辑 px 高）。**同一时间只显示一个键盘**（本移植默认不启动 wvkbd？不——原 wvkbd 仍由 autostart 启动为 hidden，互不干扰）。

---

## 5. 真机测试结果（2026-12-26，横屏 transform=1；竖屏见 5.5）

测试环境：手机硬复位后在线；`wvkbd-mobintl -H 210 --margin-bottom 54 --hidden` 进程在原位（隐藏）；fcitx5 运行中；DSI-1 当前 `transform=1`（横屏 1080×540 逻辑）。测试期间手机用户也在实时触屏操作，个别截图里出现并发手指按下的高亮/预览属正常。

### 5.1 启动与渲染

- 启动命令（osborn 会话内）：`omarchy-osk -D`（调试）或 `omarchy-osk --hidden`。
- 日志（/tmp/osk.log）：
  ```
  omarchy-osk: 46727 dictionary words
  omarchy-osk: language en (English), layout qwerty
  omarchy-osk: room for 668 extra characters
  omarchy-osk: 121 of 217 characters missing from the keymap
  omarchy-osk: added 121 extra characters to the keymap
  omarchy-osk: using xkb layout us
  show: dimensions after 48ms
  Resize 1080x270 1.000000, 3 layouts
  show: configured after 285ms, drawing took 53ms
  ```
  首次显示约 285ms（SDM660，含建 surface/popup、载词库、画字）。
- Hyprland：layer `namespace: omarchy-osk, pid …`，横屏 `xywh: 0 270 1080 270`，monitor `reserved: [0,26,0,270]`（26 顶栏 + 270 键盘独占区），窗口被自动压缩让位（foot 测试窗 1046×220 逻辑）。截图 `shot1.png`、`t3.png`：浅色 Omarchy 主题配色、圆角键、顶行带数字长按角标、底部行 `?123 , 空格 . ↵ ⌨`，2x 下清晰无模糊。
- 内存：`ps -o pid,rss,comm -C omarchy-oskd` → **RSS 26.2–26.9 MB**（26,808 KB 起；对照同机 wvkbd-mobintl 40,848 KB）。空闲 CPU 0。
- 横屏键位尺寸：逻辑宽 1080，10 列 → 每键 108×57 逻辑 px（第三行 11 单位 → 98×57）；建议的 44 逻辑 px 最小命中区满足（≥57×98 逻辑 = 114×196 物理 px）。候选条占顶部 40 逻辑 px，键盘本体 4 行×57。
- 主题/字体：`omarchy font current` 返回 JetBrainsMono Nerd Font；字体实际由 Pango 回退渲染（键帽字形正常）。

### 5.2 英文输入（fcitx5 切到 keyboard-us）

- 测试目标：`foot -a osk-typed -e sh -c 'stty raw -echo; exec cat > /tmp/osk_typed.txt'`，focuswindow 后 `fcitx5-remote -s keyboard-us`（state 1）。
- 用 tap.py（uinput 虚拟触摸）点按 omarchy-osk 的 h e l l o 空格（横屏下原始触摸坐标需换算：本机横屏 raw→逻辑 = (rx, ry/4)，详见 7.1）。
- 结果：`/tmp/osk_typed.txt` = `h e l l o  `（od: `h e l l o 空格`），**6 键全部准确上屏到 foot**；osk 调试日志 `down 648,125 / 270,68 / 972,125 / 972,125 / 918,68 / 491,239` 与键位吻合。截图 `t8.png`（用户并发按下的 's' 高亮/预览可见）。
- 说明：之前两次“文件为空”的假阴性是 `cat` 读 tty 处于规范模式（canonical）需换行才交付数据，及 uinput 设备热插拔稳定时间不足导致前几击丢失；改成 `stty raw -echo` + 3.5s settle 后稳定可复现。

### 5.3 中文拼音（fcitx5 pinyin，foot 走 text-input-v3）

- focus foot → `fcitx5-remote -s pinyin`（state 2）→ 点按 n i h a o → 截图 `t10.png`：
  - foot 内显示 fcitx5 预编辑 `z n ni hao`（带下划线；z/n 是用户并发键入）；
  - fcitx5 候选浮窗正常弹出：`1. 智能你好 2. 周年你好 3. 子女你好 4. 在 5. 这 6. 中 7. 🀄 …`，位置在 foot 光标下方，未被键盘遮挡；
  - 再点空格 → 提交中文，`/tmp/osk_typed.txt` 新增 UTF-8 字节 `E4 BD A0 E5 A5 BD` = **你好**；截图 `t11.png`。
- 结论：**omarchy-osk 按键 → fcitx5 拼音 → 候选/提交中文 全链路正常**；fcitx5 保持 input-method-v2 槽。

### 5.4 自动弹收（omarchy-osk-autoshow）

**结果：部分验证通过，隐藏逻辑未完全验证（受手机离线中断）。**

- 启动：`omarchy-osk --hidden` + `omarchy-osk-autoshow`（`OSK_DEBUG=1`）。
  - autoshow 日志：`Type Cover detached: auto-show on`、`fcitx5: ShowVirtualKeyboard`；总线 `org.fcitx.Fcitx5.VirtualKeyboard` 由 `omarchy-osk-autoshow` 持有，fcitx5 一侧另有 `org.fcitx.Fcitx5.VirtualKeyboardBackend`。说明 **fcitx5 的 VirtualKeyboard 前端对接在手机上工作**，且（`OSK_AUTOSHOW=always` 时）无需 Type Cover 检测。
  - 隐藏启动有效：autoshow 启动 4 秒后（当时 foot 测试窗已聚焦），Hyprland 层列表无 `omarchy-osk` 层，键盘保持隐藏。
  - fcitx5 的显隐请求会到达 autoshow（日志出现 `HideVirtualKeyboard` / `ShowVirtualKeyboard` 交替），autoshow 随即向 `omarchy-oskd` 发 SIGUSR1/SIGUSR2。
- **切到空工作区（应隐藏）未生效**：在把焦点切到空工作区 4 并等 1.8s 后，`omarchy-osk` 层仍存在（截图 `t12_hidden.png` 键盘仍显示）；日志为 `Hide → Show → Hide → Show` 交替，最终的 Show 让键盘留着。再聚焦 foot 时键盘正常显示（`t13_shown.png`）。
- 该次观测受**并发干扰**：测试期间手机用户一直在真实触屏操作并在 14:32 左右把 fcitx5 切到了 EN（键盘-us），且胶囊键/用户触摸会触发额外状态；因此不能断定是 autoshow 逻辑缺陷还是并发事件导致。**原本要做的干净复测（重启两进程、逐步单变量验证 显示/隐藏/拼音下不误隐藏/英文打字后 re-assert）因手机在 14:33 左右离线而未能完成。**
- 建议：在更干净的会话里复测；若仍出现“失去焦点不隐藏”，可调大 `HIDE_DELAY_MS` 或在 `on_call` 中让 Hide 覆盖紧随的 Show（短窗口），或干脆在手机上以手动开关为主（`omarchy-osk-toggle` / 胶囊键）。

### 5.5 竖屏（540×1080 逻辑，transform=0）

**未能在真机验证**：测试窗口期内手机一直处于横屏（Hyprland `transform=1`，逻辑 1080×540）；准备做竖屏切换测试（`osborn-rotate normal` → 验证 → `osborn-rotate right` 还原）时手机已离线。以下为按代码与横屏实测推算的预期，置信度较高但需复位后实测确认：

- 竖屏（transform=0，逻辑 540×1080）：启动器算得 `-H 367`（1080×0.34），横屏参数为 `-L 270`。omarchy-oskd 在探测层得到 `available = (540, 1080-26)`（宽≤高→landscape=false），使用 `normal_height=367`。
- 层几何预期：`xywh: 0 713 540 367`，`reserved: [0,26,0,367]`；窗口可用高度约 1080−26−367=687 逻辑 px。
- 行高：`367/4.7 = 78` 逻辑 px（候选条 54.6 + 4 行×78）；10 列布局键宽 54 逻辑 px（第三行 11 单位≈49）。命中区 ≥49×78 逻辑 px（98×156 物理 px），满足触控 ≥44 逻辑 px。字号 13（与横屏同一字号，行高 78 时略显小但可读；可在 config 把 `OSK_HEIGHT_RATIO` 调到 0.30–0.36 观察）。
- 横竖屏切换：omarchy-oskd 监听每次 show 时重新探测尺寸，`landscape = aw > ah` 自动选 `-H`/`-L` 与对应层；旋转后由外部脚本发 `SIGRTMIN` 切换或下次显示自动生效（与 wvkbd 相同模式）。

---

## 6. 使用、启动与回退

### 6.1 手动启动 / 切换（推荐先这样用）

```sh
# 在 osborn 的 Hyprland 会话里（或 runuser -u osborn -- env ... 前缀）:
omarchy-osk              # 显示并常驻（叠加在 wvkbd 之上；wvkbd 保持 hidden）
omarchy-osk --hidden     # 隐藏启动，之后可用 toggle/signal
omarchy-osk-toggle       # 显示/隐藏；未运行时启动
pkill -RTMIN -x omarchy-oskd  # 同 toggle
pkill -x omarchy-oskd          # 退出 omarchy-osk（不影响 wvkbd / fcitx5）
```

- **不要**加 `--auto`；不要同时显示 wvkbd（需要 wvkbd 时先 `pkill -x omarchy-oskd`，再按胶囊键/发 `pkill -RTMIN -x wvkbd-mobintl` 显示 wvkbd）。
- omarchy-osk 运行时，左边胶囊键（osborn-smartkey）的**短按仍然切换 wvkbd**（会把 wvkbd 显示出来并与 omarchy-osk 争抢空间/触摸）；**长按仍切换 fcitx5 拼音/英文**。若长期用 omarchy-osk，建议把 autostart.lua 里的 wvkbd 行注释掉（本移植未改，需用户决定）。

### 6.2 自动弹收（可选）

```sh
# 先隐藏启动键盘，再起 autoshow（fcitx5 VirtualKeyboard 前端）:
omarchy-osk --hidden &
omarchy-osk-autoshow &          # 或启用 user unit:
systemctl --user enable --now omarchy-osk-autoshow.service
```

停止：`pkill -f omarchy-osk-autoshow; pkill -x omarchy-oskd`。禁用 unit：`systemctl --user disable --now omarchy-osk-autoshow.service`。

### 6.3 回退到原 wvkbd 状态

- 安装是独立的 `/opt/omarchy-osk` + `/usr/local/bin/omarchy-*` 软链 + `~/.config/omarchy-osk/config`（+ 未启用的 unit 文件）；**回退只需**：
  ```sh
  pkill -x omarchy-oskd; pkill -f omarchy-osk-autoshow
  bash /opt/omarchy-osk/port/uninstall-aarch64.sh          # 保留 config；--purge 一并删
  ```
- 然后照旧用胶囊键短按显示/隐藏 wvkbd（`/usr/local/bin/wvkbd-mobintl -H 210 --margin-bottom 54 --hidden` 仍由 Hyprland autostart 启动）、长按切 fcitx5 IM。fcitx5 不受任何影响。

---

## 7. 遗留问题与说明

1. **自动弹收的鲁棒性**（见 5.4）：fcitx5 在一次聚焦变化里会连发 Hide/Show，autoshow 有 150ms 防抖与 1 秒 own-typing 窗口；实机在用户并发操作时观察到“切到无输入框工作区后键盘仍显示”的情况，需要更干净的复测与可能调参（`HIDE_DELAY_MS`/`OWN_TYPING_WINDOW`），或在手机上默认用手动开关（胶囊键/omarchy-osk-toggle）。
2. **没有 Fn/F1–F12 层**：符号页 `=\<` 里有 Esc/Tab/Ctrl/Alt/Super/方向/Home/End/PgUp/PgDn；无 F 键。需要 F 键得改 Rust `builtin_sets()`。
3. **无自由浮动/拖动**：仅 `--dock left|right|full` 停靠；旋转靠外部脚本（`osborn-rotate`），omarchy-osk 自己会在横竖屏间切布局和高度（本移植已分开设比例）。
4. **fcitx5 候选条与键盘遮挡**：横屏键盘独占底部 270 逻辑 px 后窗口缩小，候选窗在 foot 中显示正常；在别的应用（尤其全屏）里若光标靠下，候选窗是否被键盘盖住未逐一验证（wvkbd 用 `--margin-bottom 54` 给候选条留位，omarchy-osk 无此参数）。
5. **中文建议条不联动**：英文候选条按 omarchy-osk 自己的词库显示；fcitx5 拼音激活时它不会显示中文候选（中文候选仍在 fcitx5 浮窗），在拼音模式下敲字母时 omarchy 的英文建议条可能出现但不影响 fcitx5。
6. **胶囊键短按仍切 wvkbd**：同时存在 wvkbd（hidden）时按胶囊键会让 wvkbd 弹出来抢空间；没有改 `osborn-smartkey`（按任务要求不动现有配置）。
7. **测试注入**：横屏下 `/tmp/tap.py` 这类 uinput 触摸设备原始坐标到逻辑坐标的映射是 `lx=rx, ly=ry/4`（竖屏是 `/2,/2`）；且设备创建后约 2.5–3.5 秒才会被 Hyprland 接上，起手太快会丢击。这仅是测试工具现象，不影响真实触摸屏（用户实指触控打字已实测正常）。
8. **Word list only en/fi/sv**；中文输入依赖 fcitx5，omarchy-osk 不提供中文词库/滑行（上游如此）。
9. **fcitx5 恢复**：测试中曾把 fcitx5 当前 IM 在 keyboard-us/pinyin 间切换；收尾时见第 8 节状态。

---

## 8. 收尾状态（手机）

- **手机在 14:33 左右（本机 22:33）起离线**：Windows 侧 USB NCM 网卡（ifindex 63，“以太网 2”，426 Mbps）仍 Up，Windows 与 WSL 中 `172.16.42.1` 的 ARP 为 Incomplete/FAILED；已按指引清邻居表（`Remove-NetNeighbor -InterfaceIndex 63`、`ip neigh flush dev eth6`）并每约 15–30 秒重试 SSH 持续约 7 分钟（14:33–14:39），始终 `No route to host`。推断手机又挂起/重启中（可能又是主线内核+重 IO 问题，或用户侧操作），需硬复位后才能继续。
- **最后联系时（14:32）手机上的状态**：
  - 已安装：`/opt/omarchy-osk`（bin+data+port+patches）、`/usr/local/bin/omarchy-*` 5 个软链、`/home/osborn/.config/omarchy-osk/config`、`/etc/systemd/user/omarchy-osk-autoshow.service`（未启用）。
  - 进程：`omarchy-oskd`（由 `--hidden` 启动，由 autoshow 显示着）、`omarchy-osk-autoshow`(pid 20180)、测试用 foot 窗 `osk-typed`；`wvkbd-mobintl`(pid 893) 仍为 `-H 210 --margin-bottom 54 --hidden`（隐藏，未被杀）；`fcitx5` 正常运行，当时 IM 为 keyboard-us（EN，测试中被切换/或用户长按胶囊键切过；初始为 pinyin）。
  - 未改动：autostart.lua、monitors.lua、wvkbd 二进制、osborn-smartkey 服务与脚本、fcitx5 配置、quickshell。
- **手机恢复在线后的一键收尾/恢复命令**（在 osborn 会话环境下，或加 `runuser -u osborn -- env HOME=/home/osborn XDG_RUNTIME_DIR=/run/user/1001 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus`）：

  ```sh
  pkill -f omarchy-osk-autoshow
  pkill -x omarchy-oskd
  pkill -f 'foot -a osk-typed'
  fcitx5-remote -s pinyin          # 恢复测试前的拼音模式
  rm -f /tmp/ime_probe.py /tmp/ime_probe.log /tmp/osk.log /tmp/autoshow.log /tmp/tap*.py /tmp/osk_typed.txt /tmp/foot_try.log /tmp/a1_ws4.png
  # 确认原 wvkbd 仍是隐藏状态（不要盲目发 SIGRTMIN，它会切换显示/隐藏）：
  pgrep -a wvkbd-mobintl
  systemctl is-active osborn-smartkey.service
  ```

  若手机是硬复位/重启回来的，上述手动进程和 /tmp 文件已自动消失，autostart 会按原样只启动 `wvkbd … --hidden` 和 `fcitx5 -d`，即已恢复原状态；只需确认胶囊键短按能显示 wvkbd、长按能切 fcitx5 即可。
- 建议原会话主 agent 在手机恢复后：①执行上述收尾；②补做干净的 autoshow 测试与竖屏测试；③决定是否让 omarchy-osk 接管胶囊键短按（需要改 `osborn-smartkey`，本次按要求未改）。


---

## 9. 交付物清单（本目录 `C:/Users/mei/AppData/Local/Temp/opencode/omarchy-osk-port/`）

| 文件 | 说明 |
|---|---|
| `REPORT.md` | 本报告 |
| `artifacts/omarchy-oskd` | aarch64 stripped 二进制（922,536 B，sha256 `142bcc3c…42608`） |
| `artifacts/omarchy-osk-aarch64-osborn.tar.gz` | 可部署完整树（bin+data+port+patches+LICENSE，1,270,057 B，sha256 `f40dea70…8b70c`）；手机解包到 `/opt/omarchy-osk` 后跑 `port/install-aarch64.sh` |
| `artifacts/install-aarch64.sh` / `uninstall-aarch64.sh` / `config.example` / `omarchy-osk-autoshow.service` | 安装/卸载/配置/服务模板（tar 内也有） |
| `patches/omarchy-osk-aarch64-osborn.patch` | 相对上游 v0.1.3 的 git diff（`bin/omarchy-osk` + `port/`，Rust 源码零改动；在 `~/src/omarchy-osk` 用 `git apply` 可还原） |
| `shot1.png`、`t8.png`、`t10.png`、`t11.png`、`t12_hidden.png`、`t13_shown.png` | 横屏实机截图：初始显示 / 英文 hello 上屏 / 拼音预编辑+候选 / 提交“你好” / autoshow 测试 |

WSL 源码与构建目录：`~/src/omarchy-osk`（含上述修改与 `port/`）、`~/omarchy-osk-port/`（stage 与 tar）。手机安装路径：`/opt/omarchy-osk`、`/usr/local/bin/omarchy-*`、`/home/osborn/.config/omarchy-osk/config`、`/etc/systemd/user/omarchy-osk-autoshow.service`（未启用）。最后检查（14:41）手机仍离线。
