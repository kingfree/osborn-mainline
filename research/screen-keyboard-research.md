# Linux 小屏触摸屏幕键盘方案调研

> 设备：Smartisan Nut Pro 2（SDM660 / 4GB RAM / aarch64）  
> 系统：Arch Linux ARM + Hyprland（Omarchy 桌面配置层），Wayland，2x 缩放，逻辑分辨率 540×1080  
> 现状：自编译 wvkbd 0.21（自加 Super/Alt/Fn 层、空格拖动、旋转键）+ fcitx5 拼音（Wayland input-method + GTK/Qt 的 fcitx5 模块）  
> 调研日期：2026-12-26。以下活跃度、版本、包索引均为该日查询结果；小型新项目变化很快，使用前请复查。

## 0. 结论速览

**推荐：继续基于 wvkbd 自改，不整体替换。** 先把 fork 变基到上游 **v0.21.1**（2026-12-11），再选择性移植其他 wvkbd fork 的触摸增强，并借鉴 omarchy-osk 的“fcitx5 D-Bus 自动弹收”思路。

理由：在“Arch ARM + Hyprland + 2x 缩放 + fcitx5 拼音 + Super/Alt/Fn/旋转/拖动”这组约束下，wvkbd 是唯一同时满足以下条件的方案：

- C + cairo/pango，交叉编译和 aarch64 构建最简单；AUR 包声明支持 aarch64，当前你已能自编。
- 使用 `zwlr-layer-shell` + `zwp_virtual_keyboard_v1`，与 Hyprland 稳定配合；不带 `--auto` 时不会和 fcitx5 抢 `zwp_input_method_v2`。
- 键位、配色、层、尺寸全部在 C 头文件/命令行里，自加 Fn/Super/Alt 层和旋转键的改造成本最低。
- 上游由 Sxmo 维护，2026 年仍在发版；而大多数替代品要么绑定 Phosh/KDE，要么依赖旧的 input-method-v1，要么与 fcitx5 直接冲突。

**最值得跟踪/借代码的替代：**

1. **omarchy-osk**（Rust，v0.1.3）：唯一成体系的现代触摸键盘替代，自带滑行输入、候选词、长按、空格光标拖动、独占区停靠，并用 fcitx5 的 VirtualKeyboard D-Bus 做自动弹收。但当前**只面向 Omarchy x86_64**：发布物仅 x86_64，安装脚本硬性检查 x86_64，作者只在 Surface Pro 3 实测；且没有 Fn/F1–F12 层，540 逻辑宽度要重新调布局。**现在不直接替换，列为中期升级候选。**
2. **wvkbd-ipad**（C，2026-11-25 新建）：wvkbd 0.21 的 fork，空格触控板、长按重音、键帽下滑符号、浮动可拖键盘/分体键盘、Ctrl/Alt/Super/AltGr 都有。**最适合当作补丁来源移植到你的 C fork**；但 0 星、无滑行/预测、仅英文/阿拉伯等布局。
3. **wvkbd-touch-drag**（C，2026-12）：拖动把手 + 实时缩放，并给了 aarch64 安装包；但它是 75% ANSI 平板布局、偏 niri，**只借拖拽/缩放实现，不换布局**。

**不建议选：**

- **Maliit / 新 Plasma Keyboard / Lomiri Keyboard**：Maliit 框架仍是 input-method-unstable-v1 + text-input-v2，Plasma Keyboard 走 input-method-v1 + KWin fake-input；Hyprland 只实现 input-method-v2，**协议层就不通**。
- **Squeekboard / Stevia**：Squeekboard 上游已标记 unmaintained，Phosh 现行键盘是 Stevia；两者都强依赖 Phosh/Phosh 的 OSK D-Bus 流程，且自动弹收要和 fcitx5 争 input-method-v2。无滑行、无空格拖光标（Squeekboard-Swipe 只补了英文滑行，且 2026-12-26 才发布）。
- **Onboard**：新版有实验性 Wayland 支持，但在 Hyprland 下固定底部、不能拖动/缩放，靠 uinput 注入；ALARM 打包版还落后于 GitHub 新代码。
- **osk-sdl / unl0kr**：initramfs 解锁键盘，不是桌面会话键盘。
- **wio / celluloid**：已核实前者是类 rio 的 Wayland 合成器，后者是 mpv 的 GTK 前端，都不是屏幕键盘。

---

## 1. 关键前提：Hyprland、fcitx5 与协议约束

### 1.1 Hyprland 支持哪些协议

ALARM extra 当前是 **Hyprland 0.57.2-5**。核对其源码协议目录（v0.57.2）可见：

- 支持：`zwlr_layer_shell_v1`、`zwp_virtual_keyboard_v1`、`zwp_input_method_v2`、`text-input-unstable-v3`、`text-input-unstable-v1`。
- 不支持：`zwp_input_method_v1`、`text-input-unstable-v2`（源码中无 InputMethodV1；协议的 v1/v2 实现是 KWin 系 Maliit/Qt 键盘的依赖）。

因此协议层可分为三类：

- **A 类：layer-shell + virtual-keyboard，不绑定 input-method** —— wvkbd（非 `--auto`）、wvkbd-ipad/touch-drag。与 Hyprland 最稳，和 fcitx5 共存只需两个输入法别同时注册 `--auto`。
- **B 类：必须绑定 `zwp_input_method_v2` 才能自动工作** —— wvkbd `--auto`、Squeekboard 的自动弹收、Stevia。会和 fcitx5 争用同一个 input-method。
- **C 类：依赖 input-method-v1 / KWin / Phosh 私有流程** —— Maliit、Plasma Keyboard、Lomiri、Stevia（Phosh 绑定）——在 Hyprland 下不可用或非支持用法。

### 1.2 fcitx5 + 中文候选条的现实

- 按 fcitx5 官方 Wayland 文档，wlroots 系合成器（Sway 1.10+、Hyprland）走 `text-input-v3` + `zwp_input_method_v2` 时，fcitx5 自己作为 input method，由合成器放置它的候选 popup；GTK/Qt 应用也可继续用 fcitx5 的 IM 模块（客户端内渲染候选/预编辑）。**候选条不在屏幕键盘内部。**
- 主流 OSK 没有“把 fcitx5 候选条嵌进键盘”的通用接口；Maliit 自带的 word ribbon、omarchy-osk 的候选条都只服务自己的词典/引擎，不转发 fcitx5 候选。
- **冲突点**：wvkbd 的 `--auto` 需要 `zwp_input_method_v2`。同时用 fcitx5 拼音时应**省略 `--auto`**：wvkbd-touch-drag README 明确写“omit `--auto` so Fcitx5/Rime can keep its input-method connection”；pmOS 中文配置社区指南也总结“stevia 能自动弹收但不支持拼音；wvkbd 支持拼音但没有焦点感知，只能手动开关”。
- **可借鉴的自动弹收**：omarchy-osk 的 `omarchy-osk-autoshow` 不占 input-method，而是作为 **fcitx5 VirtualKeyboard 的 D-Bus 前端**（`org.fcitx.Fcitx.VirtualKeyboard1` 的 Show/HideVirtualKeyboard），把 fcitx5 的显示/隐藏请求转成 OSK 的 SIGUSR2/SIGUSR1。fcitx5 继续拥有 input-method。这是给现有 wvkbd 加“点输入框自动弹键盘”的最现实路径，但需在中文拼音模式下实测隐藏/上屏竞态。

### 1.3 ALARM / AUR 包源现状（2026-12-26）

| 包 | ALARM aarch64 官方库 | AUR |
|---|---|---|
| wvkbd | 无 | `wvkbd` 0.21-1（arch 含 aarch64）；`wvkbd-git` 仍停在 v0.18.r0（2025-09），别用 |
| squeekboard | extra 1.43.1-6 | `squeekboard-git` 1.43.0.r13 |
| stevia | extra 0.59.0-1 | `stevia-git` |
| maliit-keyboard / maliit-framework | **无**（只有 2015 年的 plasma-maliit 0.99） | `maliit-keyboard` 2.3.1-3、`maliit-framework` 2.3.0-3（Qt5 依赖） |
| plasma-keyboard | extra 6.8.4-1（需 KWin，Hyprland 不适用） | — |
| onboard | extra 1.4.1-14 | — |
| hyprland / fcitx5 | extra 0.57.2-5 / 5.1.25-1 | — |

> ALARM 官方库没有 wvkbd，但 AUR 的 wvkbd 包 `arch` 明确包含 aarch64，构建依赖 wayland、pango、cairo、fontconfig、libxkbcommon、scdoc 在 ALARM 均有；因此自编/改 PKGBUILD 都很轻。

---

## 2. 方案总览表

| 方案 | 许可 / 最近活动 | 技术栈与协议 | Hyprland + layer-shell | ALARM / 安装 | fcitx5 中文 | 触摸特性与硬伤 | 结论 |
|---|---|---|---|---|---|---|---|
| **wvkbd 上游** | GPL-3.0-or-later；v0.21.1 2026-12-11，活跃 | C + cairo/pango + wayland-client + xkbcommon；layer-shell、virtual-keyboard、`--auto` 时 IM-v2 | 原生支持（wlr 系） | 无官方包；AUR 0.21-1 支持 aarch64；Alpine 0.21.1 | 不加 `--auto` 可共存；候选条外置 | 点击、修饰锁、Compose 变体、横竖屏自动布局；**无滑行/预测/长按/空格拖** | **保留并升级** |
| **omarchy-osk** | GPL-3.0-only；v0.1.3 2026-10-18 | Rust（wayland-client、pango/cairo、xkbcommon）；layer-shell、virtual-keyboard、可选 IM-v2；autoshow 走 fcitx5 DBus | 专为 Hyprland/Omarchy 设计 | 仅源码；官方产物 x86_64-only，安装器检查 x86_64 + Omarchy；AUR 无 | 键经 virtual-keyboard 进入应用；autoshow 用 fcitx5 VirtualKeyboard DBus；候选条外置 | 滑行输入、候选词、长按弹窗、空格长按拖动光标、停靠到独占区；无 Fn/F 键，无自由浮动（只能停靠） | **中期候选/借鉴** |
| **wvkbd-ipad** | GPL-3.0；2026-11-25 新建，0 星 | C，基于 wvkbd 0.21；同 wvkbd 协议 | 明确面向 Hyprland/Sway/river | 仅源码；AUR 无 | 同 wvkbd | 空格触控板、长按重音、键帽下滑符号、浮动可拖、分体、音效；**无滑行/预测** | **补丁来源** |
| **wvkbd-touch-drag** | GPL-3.0；2026-12-12，0 星 | C，基于 wvkbd 0.21；层 overlay、exclusive=0、keyboard-interactivity=none | 面向 niri 的平板浮动键盘；Hyprland 理论可用 | release 提供 aarch64 包；AUR 无 | README 明确提示用 fcitx5/Rime 时不要 `--auto` | 顶栏拖动、实时缩放、记忆位置/尺寸、75% ANSI（含 Super/Alt/Fn/F1–F12）；**平板布局不适合 540 宽手机** | **借用拖动实现** |
| **hyprkbd** | GPL-3.0；最后推送 2024-07-23 | C，wvkbd fork | 目标 Hyprland/aquamarine，但 roadmap 全未勾选 | 无包 | 未知 | 无 | **弃（停更实验）** |
| **Squeekboard** | GPL-3.0-or-later；上游描述为 unmaintained；v1.43.1 2024-11-24，最后提交 2026-03 仅翻译 | Rust + GTK3；layer-shell + virtual-keyboard，建议 IM-v2 | 可运行但非支持路径：有 Hyprland 用户报告“基本可用”，但触摸选表情等 bug、全屏应用遮挡问题 | ALARM extra 1.43.1-6 | 自动弹收需 IM-v2，与 fcitx5 冲突；需手动 D-Bus 显示；候选条外置 | YAML 布局、长按/滑动选变体、emoji、按 input-purpose 切布局；**无滑行/预测/空格拖** | **不换** |
| **Squeekboard-Swipe** | GPL-3.0-or-later；2026-12-26 才创建，0 星 | Rust，Squeekboard fork；同协议/同 Phosh 依赖 | 同 Squeekboard，非独立支持 | 自带 Arch PKGBUILD，替换 squeekboard；ARM 未验证 | 同上，仍与 fcitx5 争 IM；滑行只英文 | 英文滑行 + 最多 4 候选 + 自学习 + 退格删整词；**仅 US/UK/AU 英文，无空格拖，无中文** | **仅观察/不换** |
| **Stevia**（phosh-osk-stevia） | GPL-3.0-or-later；v0.59.0 2026-11-14，活跃（2026-12-26 仍有提交） | C + GTK3；Phosh 的 sm.puri.OSK0 D-Bus、input-method-v2、layer-shell、virtual-keyboard | **Phosh 组件**：官方从 Phosh 启动；非 Phosh（niri 等）曾报“无法展开”（#70，已关闭） | ALARM extra 0.59.0-1 | 无 fcitx5 集成；实验性中日输入走 uim，不是 fcitx5 | 字符 popover、emoji、空格长按滑光标、hunspell/presage 纠错补全、vosk 语音；**无滑行/预测输入** | **不换** |
| **Maliit / Plasma Keyboard / Lomiri** | Maliit keyboard LGPL-3.0-only（2.3.1，2024-09）；Maliit framework 活跃（2026-12）但仍 IM-v1；Plasma Keyboard GPL-2.0-or-later，6.8.4，非常活跃；Lomiri LGPL-3.0，活跃 | Maliit: Qt5/QML；framework 用 input-method-unstable-v1 + text-input-v2。Plasma Keyboard: Qt6/KF6/Kirigami，IM-v1 + KWin fake-input。Lomiri: Maliit 的 QML/C++ 插件 | **不兼容**（Hyprland 无 IM-v1；Plasma Keyboard 依赖 KWin） | Maliit 无现代 ALARM 包，仅 AUR Qt5；Plasma Keyboard 有 ALARM 包但只能配 KWin；Lomiri 无 Arch 包 | 不适用 | Maliit 有 word ribbon、空格滑动光标、多语言；但协议不通 | **排除** |
| **Onboard** | GPL-3.0-or-later；GitHub 1.4.4-7，2026-12-19 活跃 | Python + GTK3；新版 Wayland 实验支持：gtk-layer-shell + uinput（/dev/uinput 权限） | Hyprland 下固定底部全宽；**不能拖动/缩放**；无 virtual-keyboard-v1 后端 | ALARM extra 是 1.4.1-14（旧）；新版需从 GitHub 自建 | 只注入按键；无候选集成 | 多布局、扫描、辅助功能强；Wayland 下动作/停靠/多布局刷新均有已知限制 | **不换** |
| **osk-sdl→unl0kr / Droidian** | osk-sdl GPL-3.0（已弃用）；unl0kr GPL-3.0；Droidian 各 fork | SDL2 全屏（旧）/ LVGL（unl0kr），initramfs；Droidian 维护 Squeekboard/Stevia/Maliit fork + Qt text-input-v3 | 不是会话级 OSK；Droidian 方案绑定 Phosh/Maliit | unl0kr 有 AUR 包；其余无 Arch 通用包 | 不适用 | 仅解锁/无触摸预测 | **排除** |

**针对本项目扩展需求的速查：**

| 方案 | Super/Alt/Fn | 横竖屏 | 可拖动/浮动 | 旋转键 |
|---|---|---|---|---|
| **wvkbd + 自改** | 原生修饰键 + 编译期 layout；你已加 Fn/Super/Alt | 按输出尺寸自动切换横竖布局 | 上游无；靠自改（你已有空格拖，可移植浮动） | 需外部 `hyprctl` 脚本或自改；你已实现 |
| **omarchy-osk** | Ctrl/Alt/Super 在 `=\<` 页；**无 Fn/F1–F12** | 按输出/缩放重算；横竖高度需分别设 | **无自由拖动**，仅 `--dock` 停靠 | 外部脚本 |
| **wvkbd-ipad** | Ctrl/Alt/Super/AltGr；无 Fn/F 键 | 继承 wvkbd 自动横竖 + 分体 | 浮动可拖（长按键盘键切换） | 外部脚本 |
| **wvkbd-touch-drag** | Super/Alt/Fn + F1–F12 + 方向键 | 按输出适配并记忆尺寸 | 顶栏拖动 + 实时缩放 | 外部脚本 |
| **Squeekboard / -Swipe** | YAML 可声明修饰键，默认手机布局不面向 Fn | 横竖屏布局/scale 可调 | 无（#196 仍开放） | 外部脚本 |
| **Stevia** | Phosh 布局为主，不适合自定义 Fn 层 | 依赖 Phosh 屏幕方向管理 | 无 | Phosh 自身 |
| **Maliit / Plasma Keyboard / Onboard** | 有修饰键/多布局；Maliit、Plasma Keyboard 协议不通，Onboard 无专用 Fn 层 | Maliit/Plasma Keyboard 有但不可用；Onboard 无横竖触控优化 | Onboard 在 Hyprland 下不可拖 | 不适用 |

---

## 3. 逐项说明

### 3.1 wvkbd：上游最新状态与各 fork

**上游**（[jjsullivan5196/wvkbd](https://github.com/jjsullivan5196/wvkbd)，主库 [git.sr.ht/~proycon/wvkbd](https://git.sr.ht/~proycon/wvkbd)）

- 许可 GPL-3.0-or-later；最新 **v0.21.1（2026-12-11）**。相对 0.21 只有两项小改动（锁屏时松开按住的键；贡献流程说明），**变基成本很低**。
- 0.21（2026-10-27）加入：单手停靠、底板透明度、`--wayland-layer` 指定 layer-shell 层级、若干触控/按键释放修复、Shift+Insert 粘贴。
- 0.20（2026-07-24）加入 `--auto`（基于输入焦点自动显隐，需 `zwp_input_method_v2`）、`--no-popup` / `--no-highlight` / 抑制按键反馈（适合锁屏）。
- 已有能力：横竖屏自动检测切换布局、SIGUSR1/2/RTMIN 显隐/切换、`-o` 输出按键（可接 clickclack 做触感/音效）、`-O` 输出滑过的键（上游建议接外部 [swipeGuess](https://git.sr.ht/~earboxer/swipeGuess) 做滑行输入，但**不是开箱即用的候选条**，社区几乎无维护）、Compose 键（Cmp+键）代替长按变体、编译期选 mobintl/deskintl 或自定义 layout。
- 关键限制：**上游明确没有“长按”概念**（按住=连续重复），也没有词预测、滑行候选、空格拖光标、浮动拖动或旋转键；这些只能自改。你的 fork 已补齐其中多项，属于合理路线。
- 包：AUR `wvkbd` 0.21-1（更新于 2026-10-30，`arch` 含 aarch64；上游 0.21.1 尚未进 AUR，可 `pkgver` 改 0.21.1 或打补丁）；Alpine `community/wvkbd` 已到 0.21.1；ALARM 官方库无包。
- **postmarketOS / Maemo Leste**：Alpine 的 wvkbd APKBUILD 是原样上游 0.21.1，只拆 mobintl/deskintl 子包，**没有 postmarketOS 专属补丁集**；postmarketOS 的 Phosh 团队目前维护的是 Stevia（Alpine `community/stevia`，maintainer 标为 team/phosh），不是 wvkbd。Maemo Leste 未发现公开的 wvkbd fork，其触屏键盘仍是 Hildon Input Method / fbkeyboard 系（git.maemo.org 有反爬，未逐项核对）。

**3.1.1 omarchy-osk（最值得跟踪的 fork/重写）**

- 仓库：[wouter-leistra/omarchy-osk](https://github.com/wouter-leistra/omarchy-osk)；GPL-3.0-only；v0.1.3（2026-10-18）；Rust 重写，README 说明最早是 wvkbd 的 C fork，后全部重写，但保留 GPL-3.0 与 wvkbd 历史。
- **设计对齐 Hyprland**：layer-shell、virtual-keyboard-v1、可选 input-method-v2（仅 `--auto`/im_auto 时绑定，默认关闭）、fractional scale、独占区停靠（默认 exclusive=true，窗口会自动缩小让位；可 `--non-exclusive` 叠加）。命名空间可用于 Hyprland layer rule（blur/slide）。
- **触摸特性**（[README](https://github.com/wouter-leistra/omarchy-osk#features)）：
  - 滑行输入 + 候选条；空格横滑切换语言；滑行后立刻退格删整词；内置英语、芬兰语、瑞典语词表，其他语言可下载 FrequencyWords 词表并过滤（仅拉丁字母类）。
  - 每语言布局来自 HeliBoard（约 80 布局），长按变体来自 HeliBoard/内置表；长按空格滑动移动光标、双击空格输入句点、自动大写。
  - 独占区停靠，可设高度比例（默认屏幕高度 40%）/左右停靠比例；触控笔/鼠标支持；主题跟随 Omarchy。
  - 修饰键：`=\<` 第二符号页有 Ctrl/Alt/Super、Esc/Tab、方向/Home/End/PgUp/PgDn；**没有 F1–F12/Fn 层**，内置布局/层是 Rust `builtin_sets()`，加 Fn 层要改 Rust。
  - 没有自由浮动拖动（只有 `--dock left|right|full` 停靠）；旋转需外部脚本。
- **fcitx5 集成亮点**：autoshow 守护进程调用 fcitx5 的 VirtualKeyboard D-Bus；不走 `--auto` 时 omarchy-osk 不抢 input-method，fcitx5 继续管中文候选。
- **资源/性能**（作者在 Surface Pro 3，i5-4300U/4GB/Hyprland 0.56，2160×576，英/芬词表 96k 词，[README Performance](https://github.com/wouter-leistra/omarchy-osk#performance)）：
  - 显示时 RSS/PSS 26.0/13.6 MB；隐藏时 26.0/15.9 MB；空闲 CPU 0；显示 2.6 ms、启动 31 ms。
  - 与其 C 前身相比：C 版显示时 RSS/PSS 39.7/27.4 MB，滑行解码中位 7.1 ms；Rust 版 0.49 ms。**这是作者的 x86_64 数据，且 C 前身比上游 wvkbd 多了滑行/词库，不能当作上游 wvkbd 的内存数据。**
- **硬伤**：
  - **官方只支持 Omarchy x86_64**：安装脚本检查 `uname -m == x86_64` 与 `omarchy` 命令，v0.1.3 只发布 `omarchy-osk-x86_64.tar.gz`；README 明说只在 Surface Pro 3 + Omarchy 4.0.5 测试，其他设备不保证。
  - 源码/Cargo 未见架构专用汇编，理论上可在 aarch64 用 Rust 自编；但这是未验证移植，Omarchy 插件补丁、菜单/锁屏补丁都是按特定 Omarchy 版本打的。
  - 版本仅 0.1.x、单维护者、1 星左右，强绑定 Omarchy 版本；不是“装上就忘”的基础设施。
  - 540 逻辑宽度下的默认底行（单位合计约 11u）意味着每键约 49 逻辑 px，比平板布局紧；需要在实机验证触摸精度和高度比例（1080 高的 40% = 432 逻辑 px 可用，但横屏 540 高时 40% 只有 216 逻辑 px，键会太小）。

**3.1.2 wvkbd-ipad（C，最适合借补丁）**

- 仓库：[CyberMer/wvkbd-ipad](https://github.com/CyberMer/wvkbd-ipad)；GPL-3.0；2026-11-25 创建/最后推送，0 星；基于 wvkbd 0.21。
- 面向 “Wayland tablets and 2-in-1s”，明确列 Hyprland、Sway、river。功能：
  - 按住字母弹出重音气泡并滑选；键帽下滑输入第二字符（key flicks）；空格长按切换为触控板移动光标；双击空格句点；Shift 滑到字母、双击 Shift 锁定；键盘音效。
  - 长按右下键盘键：全宽 → 浮动 → 分体（横屏）循环；**浮动状态可拖动**（README 描述为拖键盘键）。
  - 特殊布局有 Ctr/Alt/Sup/AltGr（`layout.ipad.h`），另有撤销/重做键；**无 F1–F12/Fn 层**。
  - 布局仅 iPad 英文、阿拉伯语、数字/符号页、emoji（另有上游 mobintl/deskintl 可编译）。
- 明确不支持：听写、**词建议/自动纠错、滑行输入**、双指触控板/捏合（引擎只跟单触点）、多码点 emoji。
- 价值：它是 wvkbd C 代码，新功能（触控板、气泡、浮动拖动）最容易被搬进你的 fork；风险是单人项目、代码落地约一个月且仅一次推送、无社区验证、默认布局不是手机布局。可与自己的布局/旋转键合并，或把它的触摸引擎补丁 cherry-pick 回你的 0.21.1 基线。

**3.1.3 wvkbd-touch-drag（只借拖拽/缩放）**

- 仓库：[AnRainStu/wvkbd-touch-drag](https://github.com/AnRainStu/wvkbd-touch-drag)；GPL-3.0；v0.21-touch-drag.8；2026-12-10 创建、12 更新；0 星；基于 wvkbd 0.21 commit 4ae7824。
- 面向 niri 与 aarch64 平板：release 直接提供 `wvkbd-touch-drag-0.21-8-aarch64.pkg.tar.zst`（无签名、有 SHA256），Arch ARM 用 `pacman -U`；不冲突/不替代上游 wvkbd 路径。
- 能力：顶栏拖动把手（触摸专属、不发键）、位置/尺寸持久化、实时缩放（键盘比例不变）、`--bg-alpha`、圆角、DMS dock 按钮、默认六行 75% ANSI（含 Super/Alt/Fn、F1–F12、方向键）；omarchy 风格 432px 键区在 2048×1280 逻辑屏上测试。
- 重要提示：README 写用 fcitx5/Rime 时**省略 `--auto`**，否则 fcitx5 失去 input-method 连接。
- 价值：拖动手柄 + 实时缩放 + 持久化代码可直接移植到你的浮动/拖动需求；但布局、顶栏按钮、niri 假设不适合直接换用。

**3.1.4 hyprkbd**

- [JeanSchoeller/hyprkbd](https://github.com/JeanSchoeller/hyprkbd)：2024-07-23 从 wvkbd fork，目标是把 wvkbd 迁到 Hyprland 的 aquamarine；README roadmap 全部未勾选，最后推送 2024-07-23，4 星。两年多无更新，**不要采用**。

**3.1.5 其他 fork / 补丁**

- **wvkbd 滑行/预测补丁**：GitHub 上没有其他活跃的 wvkbd 滑行/预测 fork；能查到的成体系实现就是 omarchy-osk（已不是 C）。上游 `-O` + swipeGuess 是外部管道，不是候选条 UI。
- **Sxmo**：wvkbd 的主维护方；如果你的用法接近 Sxmo（信号显隐、布局编译期配置），方向一致。
- **集成脚本（不是键盘本身）**：[Blakeinstein/dms-plugin-touch](https://github.com/Blakeinstein/dms-plugin-touch) 提供 wvkbd 按钮、平板模式、自动旋转、Hyprland 触摸手势；[thesimonharms/omarchy-wvkbd-plugin](https://github.com/thesimonharms/omarchy-wvkbd-plugin) 已迁至 git.simonharms.com。可按需参考，不改变方案选择。

### 3.2 Squeekboard 与 Stevia

**Squeekboard**（[GitLab](https://gitlab.gnome.org/World/Phosh/squeekboard)）

- 现状：GitLab 项目描述直接写 **“This software is unmaintained.”**；最新发布 v1.43.1（2024-11-24）；最后提交 2026-03-31 是哈萨克语翻译；Phosh 现行默认键盘是 Stevia。ALARM 仍打包 squeekboard 1.43.1-6，但这不是活跃项目。
- 脱离 Phosh 在 Hyprland 下跑？
  - README 写：合成器需要 layer-shell + virtual-keyboard-v1，**强烈建议** input-method-v2。Hyprland 三者都有，所以“协议上可跑”；Hyprland 用户也报告“基本能正常打字”（#393）。
  - 但它的面板显隐原本就是 Phosh 的 `sm.puri.OSK0` D-Bus / GNOME gsettings 流程；独立运行时没有 Phosh 会话管理器会出警告，NixOS+Sway 有“卡住不显示”的报告（#426）；全屏/信息亭窗口会盖住它（#438，讨论建议用 overlay 层，README 未见层级参数）；触摸选择 emoji/布局菜单在 Hyprland 上报过指针悬停问题（#393）。
  - **和 fcitx5 的关键冲突**：Squeekboard 的自动弹出依赖 input-method-v2 + Phosh 流程；fcitx5 已占用 input-method-v2 时，它无法作为 IM 收到 text-input 激活，只能手动 `busctl call --user sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b true` 或走 debug 环境变量强显。没有“像 omarchy-osk 那样用 fcitx5 DBus 驱动”的上游实现。
- 触摸：YAML 自定义布局，长按/滑动选变体，按 input-purpose（数字/终端/emoji）切布局，emoji；**无滑行输入、无词预测、无空格拖光标**。空格滑光标是 2020 年就开的 feature request #196；滑行输入是 #52（另一个 #289 被并/关）；上游没有实现。
- 代码/资源：Rust + GTK3，Meson 构建，依赖 feedbackd、gnome-desktop、gtk3 等；为 Librem 5（3GB RAM）设计，4GB 手机能跑，但内存/启动开销高于纯 cairo/pango 的 wvkbd；没有找到官方 RSS 数字。

**Squeekboard 相关 fork：**

| Fork | 内容 | 判断 |
|---|---|---|
| [Squeekboard-Swipe](https://github.com/Imdabossou/Squeekboard-Swipe) | 2026-12-26 创建（调研当天），0 星，GPL-3.0-or-later；在 Squeekboard 中内置英文滑行：滑行时显示猜测、抬手给最多 4 个候选、空格与句首大写、滑行后一键退格删整词、上滑取消、手输两次的词可学；gsettings 可关；**仅 US/UK/AU 英文**，其他布局退回点击 | 技术有趣（声称真实滑行首猜 90%、前四 97%），但刚发布、English-only、无空格拖、仍继承 Squeekboard 的 Phosh/IM 依赖；对中文日常机不构成替换理由，只值得观察 |
| [JPyke3/squeekboard](https://github.com/JPyke3/squeekboard) | 2026-12-11 新建，0 星，GPL-3.0；为 KDE Plasma Wayland 加 uinput 后端、wl_output 选择、多触点 rollover、按键重复 | 很新且偏 KDE；uinput 理论上可绕开 virtual-keyboard 的合成器差异，但仍无滑行/预测，自动弹收依赖未变；不推荐 |
| [FuriLabs/squeekboard](https://github.com/FuriLabs/squeekboard) | 2024-05 创建、2026-10 更新，0 星；描述为 “temporary fork of squeekboard” | 描述仅称“temporary fork of squeekboard”，公开差异化信息有限；不推荐 |
| [droidian/squeekboard](https://github.com/droidian/squeekboard) | 29 星，最后推送 2024-05；Droidian 的 Squeekboard 打包分支 | 陈旧；从提交时间看 Droidian 的活跃 fork 已转向 phosh-osk-stub/Stevia 与 Maliit |
| [canonical/ubuntu-frame-osk](https://github.com/canonical/ubuntu-frame-osk) | 2026-11 仍活跃，GPL-3.0，基于 Squeekboard | 面向 Ubuntu Frame 信息亭/嵌入式的固定键盘，不是通用桌面 OSK |
| [valderman/squeekboard-sway](https://github.com/valderman/squeekboard-sway) | 2020 年 Sway 实验性修改 | 停更 6 年；仅历史参考 |

**Stevia**（[GitLab](https://gitlab.gnome.org/World/Phosh/stevia)，原 phosh-osk-stub，二进制 `phosh-osk-stevia`）

- 现状：Phosh 默认 OSK；GPL-3.0-or-later；v0.59.0（2026-11-14）；2026-12-26 仍有提交；ALARM extra 0.59.0-1；Alpine community/stevia 由 postmarketOS 的 Phosh 团队维护。
- 技术：C + GTK3；同时用 `input-method-unstable-v2`（配合 text-input-v3）与 virtual-keyboard；暴露 `sm.puri.OSK0` D-Bus；官方 manpage 写明需作为 `sm.puri.OSK0.desktop` 由 Phosh 启动。
- 触摸丰富：字符 popover（2026-12-26 刚合并滑动选择）、emoji、**空格长按滑光标**、hunspell 拼写纠正、presage 词语补全、可接 pipe 补全器、vosk 语音、按 app-id 禁止弹出、检测硬件键盘；**无滑行输入**；实验性中文/日文走 uim（不是 fcitx5 候选）。
- 为什么在 Hyprland 不合适：它不是通用 wlroots OSK；脱离 Phosh 时曾有 v0.45–0.48 在 niri 上“完全不展开”的 issue（#70，已关闭）；即便能手动拉起，fcitx5 已占 input-method-v2，Stevia 无法同时作为 IM，也没有 fcitx5 候选集成。**对你是“Phosh 生态默认件”，不是替换项。**

### 3.3 Maliit / Plasma Mobile / Plasma Keyboard / Lomiri

- **Maliit**（[keyboard](https://github.com/maliit/keyboard) 2.3.1，GPL/LGPL 混合，最后推送 2024-09；[framework](https://github.com/maliit/framework) 2.3.0，LGPL-2.1，2026-12-14 仍有提交）：
  - Qt5/QML，Maliit Keyboard 是 Maliit Framework 的插件；Maliit Keyboard 本身融合了 Ubuntu Keyboard 与 Lomiri Keyboard 的 UI 工作（README 明确说明）。
  - **协议阻塞**：framework 的 CMake 仍只引入 `input-method-unstable-v1`，连接层还用 `text-input-unstable-v2`；Wayland 平台走 Qt5 Wayland client。Hyprland 只有 input-method-v2 / text-input-v1,v3，**没有兼容路径**。
  - 触摸功能本身不错（word ribbon 候选词、长按空格滑光标、多语言/emoji、按 input purpose 切布局），但用不上。
  - Arch：ALARM 无现代 maliit 包；ALARM 未打包；AUR 的 maliit-keyboard/framework 仍是 Qt5 依赖，aarch64 能否编译需自行验证。不推荐投入。
- **Plasma Keyboard**（[invent.kde.org/plasma/plasma-keyboard](https://invent.kde.org/plasma/plasma-keyboard)，不是 Maliit）：Plasma 6 的新虚拟键盘，Qt6/KF6/Kirigami，自研输入引擎；支持 libpinyin（拼音）、anthy、libhangul、libchewing 等内置 text composer；活跃（2026-12-26 提交）。但它 **用 input-method-v1 与 KWin 通信，并用 KWin fake-input 协议模拟 Meta/Ctrl**，README 的开发/测试全部围绕 KWin；Hyprland 没有 input-method-v1 和 KWin fake-input，**完全不可用**，ALARM 的 plasma-keyboard 包对你没意义。
- **Ubuntu Touch / Lomiri Keyboard**（[GitLab](https://gitlab.com/ubports/development/core/lomiri-keyboard)，LGPL-3.0，v1.2.0 2026-08-18，2026-12-21 仍有提交）：README 自述“QML and C++ based Keyboard Plugin for Maliit”；仍是 Maliit 插件，受同一 input-method-v1 约束，而且没有 Arch 包。它属于“Maliit 生态的上游来源之一”，不是独立可替换项。

### 3.4 Onboard

- 仓库：[onboard-osk/onboard](https://github.com/onboard-osk/onboard)（新版维护仓库），GPL-3.0-or-later，README 顶部版本 1.4.4-7，最后推送 2026-12-19；官方仍主要面向 X11。
- 新版 Wayland 实验支持（[README.WAYLAND.md](https://github.com/onboard-osk/onboard/blob/main/README.WAYLAND.md)）：
  - KDE 用 KWin 窗口规则；GNOME 用自带 Shell 扩展或回退 XWayland；**Sway/Hyprland 等有 wlr-layer-shell 的合成器回退到 gtk-layer-shell**：键盘变成底部全宽 layer surface，**不能像普通窗口一样拖动/缩放**，作者注明“未来才可能加 margin-based drag”。
  - 按键注入靠 **uinput**（需安装 udev 规则给用户 /dev/uinput 权限）；不是 virtual-keyboard-v1。开发者自己列出“将来实现 virtual-keyboard-v1 可去掉 uinput 权限要求”。
  - 已知限制：KDE/GNOME 以外停靠、移动、缩放不可用；多布局切换刷新延迟/失败；AT-SPI 文本片段不稳定等。
- 打包：ALARM extra 是 onboard 1.4.1-14（2026-03-31），上述 1.4.4-7 的 Wayland 代码需要从 GitHub 自建。
- 对 Nut Pro 2：不能拖、不能浮动、无滑行/预测、依赖 uinput，Python/GTK 体量也不占优。**不如继续 wvkbd。**

### 3.5 osk-sdl、Droidian OSK、Ubuntu Touch 与其他

- **OSK-sdl → unl0kr**：osk-sdl 是早期 postmarketOS 在 initramfs 解锁 LUKS 用的 SDL2 全屏键盘，Arch 打包项目 [ShapeShifter499/osk-sdl_arch](https://github.com/ShapeShifter499/osk-sdl_arch) 已标注 “DEPRECATED, SEE Unl0kr INSTEAD”；unl0kr 基于 LVGL，现属 postmarketOS 的 buffybox（[droidian/unl0kr](https://github.com/droidian/unl0kr)、AUR `unl0kr`）。omarchy-osk README 也说明其 boot 密码提示用的是 unl0kr（US/DE/ES/FR 布局、无滑行/预测）。**它只在启动解锁阶段运行，不能替代会话键盘。**
- **Droidian 的 OSK**：Droidian 是 Debian/Phosh 系手机发行版；它维护 [droidian/squeekboard](https://github.com/droidian/squeekboard)（停更 2024-05）、[droidian/phosh-osk-stub](https://github.com/droidian/phosh-osk-stub)（Stevia 前身的分支，2026-08 更新）、[droidian/maliit-keyboard](https://github.com/droidian/maliit-keyboard)（2026-04）、[droidian/qt6-text-input-v3](https://github.com/droidian/qt6-text-input-v3)（Qt text-input-v3 适配）。它们是**发行版适配 fork**，没有面向 Hyprland 的独立通用 OSK；对 Arch ARM + Hyprland 不可直接复用。
- **wio**：[Rubo3/wio](https://github.com/Rubo3/wio) 是类 Plan 9 rio 的 Wayland 合成器（C，BSD-3-Clause），不是键盘；AUR 的 `wio` 包是另一款工具。**celluloid**：[celluloid-player/celluloid](https://github.com/celluloid-player/celluloid) 是 mpv 的 GTK 前端（视频播放器）。两者均与 OSK 无关。

---

## 4. 输入法侧：fcitx5 候选条、fcitx5-android、ibus

- **fcitx5（保持）**：中文输入的候选条由 fcitx5 渲染/管理，不随 OSK 改变。在 Hyprland 下：
  - 原生 Wayland 应用走 text-input-v3，fcitx5 作为 input-method-v2 提供 popup 候选，合成器按文本光标定位 popup；
  - GTK/Qt 的 fcitx5 IM 模块在应用内渲染候选；
  - 因此“候选条在键盘里”不会因为换 Squeekboard/Stevia/Maliit 自动实现；反过来，换掉 fcitx5 也没有更好选择。
  - 触屏可调项主要在 fcitx5 的 classicui 主题/字体、候选数量/竖排/每屏 DPI 等（主题包如 fcitx5-material-color 可用，但大字号/高对比要自己改）。换皮肤不能把候选窗变成键盘的一部分。
  - AUR 的 `fcitx5-commit` 等插件可让其他程序通过 D-Bus 提交文本，但不是候选条方案，不建议为此增加链路。
- **fcitx5-android**（[fcitx5-android/fcitx5-android](https://github.com/fcitx5-android/fcitx5-android)，LGPL-2.1，Kotlin，2026-12-26 仍活跃）：Android 应用（把 fcitx5 框架与引擎移植到 Android，自带键盘 UI/candidates）。**不能在 Arch Linux ARM/Wayland 上作为 OSK 使用**；除非你跑 Waydroid 且只在 Android 容器里用，与 Hyprland 桌面键盘无关。
- **ibus**：GNOME 系默认框架；在 Hyprland 上同样依赖 text-input + 候选 popup，生态对 Hyprland/触屏的适配不如 fcitx5，切换只会增加迁移成本，换不来“嵌入式候选条”。**不建议切。**
- **能否自研嵌入候选**：理论上可让 OSK 通过 fcitx5 的 D-Bus 接口读取候选/预编辑并自绘候选行（工作量与维护成本都大，且不同版本接口稳定性需自行承担）；在“继续 wvkbd”的推荐路线里，优先级低于移植 autoshow 与触控补丁，不建议作为第一步。

---

## 5. 资源占用与 SDM660（4GB RAM）适配

| 方案 | 依据 | 对 SDM660/4GB 的判断 |
|---|---|---|
| **wvkbd** | C + cairo/pango + wayland/xkbcommon；未找到上游官方 RSS 数据 | 无 Qt/GTK 会话依赖，四者中基线最轻。omarchy README 测其 **C 前身（带滑行/词库、2160×576）** 显示时 RSS/PSS 39.7/27.4 MB；上游纯键盘、小屏下应更低，但请以实机 `smem`/日志为准。**4GB 最稳。** |
| **omarchy-osk** | 作者在 i5-4300U / Hyprland 0.56 实测：显示 26.0/13.6 MB RSS/PSS，空闲 CPU 0，显示 2.6 ms，滑行解码中位 0.49 ms、95 分位 1.9 ms（2400 条测试） | 常驻内存 26 MB 对 4GB 很友好；无空闲 CPU 占用。但数据是 x86_64，SDM660 大核 A73/小核 A53 会慢数倍、未实测；滑行解码大概率仍可交互，仍需真机验证首字延迟和发热。 |
| **Squeekboard / Stevia** | Rust/GTK3；无官方 RSS；二者都面向 Librem 5（3GB RAM） | 能跑，但 GTK3 + 较多后台组件（feedbackd、gnome-desktop 等）通常比 wvkbd 重；在本机优势不大。 |
| **Maliit / Plasma Keyboard** | Qt5/QML 或 Qt6/KF6；无公开小屏 RSS | 对 4GB 手机不算不可接受（Plasma Mobile 即跑在这类设备上），但协议不兼容已直接排除，比较资源无意义。 |
| **Onboard** | Python + GTK3 + 可选 hunspell/AT-SPI 等 | 体量/启动开销偏大；Wayland 实验特性不完整；不推荐。 |
| **osk-sdl/unl0kr** | 启动早期独立程序 | 与桌面会话不并存，不参与比较。 |

> 备注：RSS 与 PSS 不同；上表只有 omarchy-osk 的数据是作者公开的实测值，且是 x86_64。**不要把 39.7 MB 当成上游 wvkbd 的官方数字**，它是 omarchy README 里的 C 前身对照值。建议在 Nut Pro 2 上先用 `smem -P wvkbd` 或 `ps -o rss= -p $(pidof wvkbd-mobintl)` 记录当前 fork 基线，再评估移植后增量。

---

## 6. 推荐路线与集成步骤

### 路线 A（推荐）：继续 wvkbd，变基 + 移植补丁

1. **变基到 v0.21.1**：备份你的 fork 分支；将自改提交（Super/Alt/Fn 层、空格拖动、旋转键、主题等）`git rebase v0.21.1`。0.21→0.21.1 只有两项小改动，冲突预计集中在 layout/config/keymap 头文件；合并后把 AUR PKGBUILD 的 `pkgver` 升到 0.21.1（AUR 目前仍 0.21-1）。风险低，先做。
2. **选择性移植触控增强**（按价值从高到低）：
   - 空格触控板光标模式：从 [wvkbd-ipad](https://github.com/CyberMer/wvkbd-ipad) 移植长按定时器、光标移动模式（README 的 “space-bar trackpad”），先在一个分支上只加这一项，验证与 fcitx5 候选窗的焦点/触摸不冲突。
   - 浮动拖动/实时缩放：参考 wvkbd-ipad 的浮动键盘拖动，或 [wvkbd-touch-drag](https://github.com/AnRainStu/wvkbd-touch-drag) 的顶栏拖动把手 + 尺寸持久化 + 实时缩放；实现为可选启动参数，默认仍保持你现在的底部布局。
   - 长按变体/键帽下滑符号：从 wvkbd-ipad 移植重音气泡与 key flicks；注意你的中文场景主要用 fcitx5，重音/符号是加分项而非刚需，别为它破坏现有 Fn 层。
3. **可选：移植 fcitx5 VirtualKeyboard D-Bus 自动弹收**：参考 [omarchy-osk-autoshow](https://github.com/wouter-leistra/omarchy-osk/blob/main/bin/omarchy-osk-autoshow) 的职责划分（D-Bus 前端监听 Show/HideVirtualKeyboard → 给你的 wvkbd 发 SIGUSR2/SIGUSR1；自己打字后短时间忽略 fcitx5 的 hide 回声）。**不要打开 wvkbd `--auto`**。风险：fcitx5 版本或虚拟键盘插件行为差异；中文拼音上屏/切换时可能误隐藏，需加 own-typing 冷却与白名单测试。
4. **fcitx5 候选条触屏优化**：改 classicui 主题/字体/候选数和排列；不要期待嵌入 wvkbd。验证：拼音上屏时候选位置、键盘是否遮挡候选、2x 下的点击目标。
5. **保持旋转键/布局逻辑**：屏幕旋转继续用外部 `hyprctl` 脚本 + wvkbd 横竖屏自动布局；新加的浮动/触控板状态在旋转后要复位（提醒：wvkbd-ipad 也依赖输出尺寸变化，自改时需在旋转后重算键盘几何）。
6. **验收清单**：
   - 2x 缩放、540×1080 下所有主键命中区 ≥44 逻辑 px（约 88 物理 px），空格/退格/回车不误触；
   - 中文：fcitx5 拼音预编辑、候选点击/数字选词、上屏、中英切换正常；原生 Wayland 应用（text-input-v3）与 GTK/Qt IM 模块应用各测一个；
   - 自动弹收不抢 fcitx5；关闭/开启键盘后焦点仍在原输入框；
   - 旋转后布局、拖动位置、触控板模式状态正常；
   - 用 `smem`/`pidstat` 记录 RSS 与空闲 CPU，确认无空闲唤醒上涨。

**路线 A 的总体风险**：中低。主要是 C 头文件布局冲突、触控板/长按状态机与 fcitx5 的交互、实时缩放后的 buffer 尺寸/2x 渲染、D-Bus autoshow 的竞态；都是可在自己 fork 内回滚的改动，且上游 0.21.1 与 AUR 包更新路径清晰。

### 路线 B（条件性替换）：移植 omarchy-osk

仅当你把“内置滑行输入 + 候选词 + 自动弹收”列为硬需求，并愿意承担维护 ARM 移植时考虑：

1. 在 ALARM 安装 Rust 工具链与 pango/cairo/libxkbcommon 开发包，按仓库 `Cargo.toml` 构建 `omarchy-oskd`（源码未见 x86 专用汇编，但官方无 ARM 构建，属未验证移植）。
2. **不要用 `install.sh`**（硬检查 x86_64 + Omarchy 命令）；手写 systemd user service/启动脚本，设置 `--xkb`（或依赖 Hyprland 的 kb_layout）、`--langs`、`OSK_HEIGHT_RATIO`/`-H`/`-L` 等尺寸参数；绕开依赖 Omarchy 路径的 theme/menu/lock 补丁。
3. 针对 540 逻辑宽度与 2x 缩放调布局：先测默认 10 列布局的每键宽度/命中率；必要时减少每行键数或调高度比例（默认 0.40；横屏 540 高时要另设，不然键盘过矮）；确认 layer-shell 的 exclusive zone 停靠与你想要的“不遮挡输入框”策略匹配。
4. 触摸扩展：Super/Alt/Ctrl 已有（在 `=\<` 页）；若要 Fn/F1–F12 层需改 Rust `builtin_sets()` 并重新编译；旋转需外部脚本；没有自由浮动拖动，只能 `--dock left|right|full` + 宽度比例。
5. 中文：仍保留 fcitx5 拼音与 GTK/Qt 模块；omarchy-osk 的滑行/候选只对拉丁语言词表生效，**不会替代中文输入法**。启用其 fcitx5 VirtualKeyboard autoshow 并在拼音模式下测试：中文候选、上屏、切换窗口时是否会被误判/误隐藏。
6. 验收同路线 A；额外测滑行识别延迟（SDM660 上 Cortex-A73/A53 远慢于作者 i5-4300U）、词库首次构建/内存映射耗时、后台 CPU。

**路线 B 风险高**：官方只支持 Omarchy 4.0.x x86_64 / Surface Pro 3；项目 0.1.x、单维护者、1 星左右；改造代码与 Omarchy 强耦合（menu/lock/theme 补丁按版本打）；ARM 上性能与稳定性无公开验证；Fn 层/自由拖动/中文候选嵌入都要自己补；GPL-3.0-only 与 wvkbd 的 GPL-3.0-or-later 合并时需注意许可证兼容与声明。**因此只作为中期评估，不现在替换。**

### 路线 C（仅观察）：Squeekboard-Swipe / Stevia

- 若你只是想给**英文**输入加滑行、且能接受刚发布项目与 Phosh 系依赖，Squeekboard-Swipe 可单独在测试机评估；但它无空格拖、无中文滑行（中文候选仍靠 fcitx5 外置窗），与现有 wvkbd 自改相比是横向甚至倒退，**不推荐替换生产环境**。
- 若未来改投 Phosh 会话（而非 Hyprland/Omarchy），Stevia 0.59.0 是更顺的选择（ALARM 已打包、自动弹收、补全、空格滑光标），但中文需走它的 uim 实验路径或另行与 fcitx5 协作，脱离 Phosh 的 Hyprland 不是它的支持场景。

### 何时重新评估替换

满足以下任一条件时，再把 omarchy-osk 或后继项目提升为替换候选：

- 官方出现 aarch64 构建/打包，或至少有人在 ARM 手机上跑通 layer-shell + 2x 缩放 + 旋转；
- 有手机宽度（≈540 逻辑 px）布局或可配置每行键数，并补上 Fn/F 层与自由拖动；
- 其 Omarchy 耦合被拆成独立 Hyprland 组件，且发布节奏进入 1.0/多维护者阶段；
- 或者你愿意长期维护 Rust 移植——那时它的滑行/候选/autoshow 才真正抵消移植成本。

---

## 7. 来源链接

**wvkbd 与 fork**

- wvkbd 上游（GitHub 镜像，CHANGELOG / README）：https://github.com/jjsullivan5196/wvkbd · https://github.com/jjsullivan5196/wvkbd/blob/master/CHANGELOG.md · 上游 https://git.sr.ht/~proycon/wvkbd
- AUR wvkbd：https://aur.archlinux.org/packages/wvkbd ；Alpine APKBUILD：https://gitlab.alpinelinux.org/alpine/aports/-/blob/master/community/wvkbd/APKBUILD
- omarchy-osk：https://github.com/wouter-leistra/omarchy-osk （README、Performance、bin/omarchy-osk-autoshow、releases/tag/v0.1.3）
- wvkbd-ipad：https://github.com/CyberMer/wvkbd-ipad
- wvkbd-touch-drag：https://github.com/AnRainStu/wvkbd-touch-drag （releases/tag/v0.21-touch-drag.8）
- hyprkbd：https://github.com/JeanSchoeller/hyprkbd
- DMS touch 插件：https://github.com/Blakeinstein/dms-plugin-touch
- 社区 pmOS 中文/键盘指南：https://github.com/riltd/mi5x-postmarketos-guide

**Squeekboard / Stevia**

- Squeekboard：https://gitlab.gnome.org/World/Phosh/squeekboard （项目描述 “unmaintained”；issues #195 #196 #393 #426 #438）
- Squeekboard-Swipe：https://github.com/Imdabossou/Squeekboard-Swipe
- JPyke3/squeekboard：https://github.com/JPyke3/squeekboard
- FuriLabs/squeekboard：https://github.com/FuriLabs/squeekboard
- droidian/squeekboard：https://github.com/droidian/squeekboard ；ubuntu-frame-osk：https://github.com/canonical/ubuntu-frame-osk ；squeekboard-sway：https://github.com/valderman/squeekboard-sway
- Stevia：https://gitlab.gnome.org/World/Phosh/stevia （README、doc/phosh-osk-stevia.rst、issue #70）；Alpine APKBUILD：https://gitlab.alpinelinux.org/alpine/aports/-/blob/master/community/stevia/APKBUILD

**Maliit / Plasma / Lomiri**

- Maliit Keyboard：https://github.com/maliit/keyboard ；Maliit Framework：https://github.com/maliit/framework ；协议引用见 https://github.com/maliit/framework/blob/master/CMakeLists.txt
- AUR maliit-keyboard / maliit-framework：https://aur.archlinux.org/packages/maliit-keyboard · https://aur.archlinux.org/packages/maliit-framework
- Plasma Keyboard：https://invent.kde.org/plasma/plasma-keyboard （README）
- Lomiri Keyboard：https://gitlab.com/ubports/development/core/lomiri-keyboard

**Onboard / osk-sdl / Droidian / 其他**

- Onboard：https://github.com/onboard-osk/onboard ；Wayland 说明：https://github.com/onboard-osk/onboard/blob/main/README.WAYLAND.md
- osk-sdl Arch 包（弃用声明）：https://github.com/ShapeShifter499/osk-sdl_arch ；unl0kr：https://github.com/droidian/unl0kr
- Droidian fork：https://github.com/droidian/phosh-osk-stub · https://github.com/droidian/maliit-keyboard · https://github.com/droidian/qt6-text-input-v3
- wio：https://github.com/Rubo3/wio ；celluloid：https://github.com/celluloid-player/celluloid
- KDE Plasma Keyboard 打包信息：https://archlinuxarm.org/packages/aarch64/plasma-keyboard

**Hyprland / fcitx5 / 包索引**

- Hyprland v0.57.2 协议源码：https://github.com/hyprwm/Hyprland/tree/v0.57.2/src/protocols （InputMethodV2、TextInputV3、VirtualKeyboard）
- fcitx5 Wayland 文档：https://fcitx-im.org/wiki/Using_Fcitx_5_on_Wayland
- fcitx5-android：https://github.com/fcitx5-android/fcitx5-android
- Arch Linux ARM 包搜索：https://archlinuxarm.org/packages （aarch64/extra：squeekboard、stevia、onboard、hyprland、fcitx5 等）；Arch 官方包搜索：https://archlinux.org/packages/ ；AUR RPC：https://aur.archlinux.org/rpc/v5/
