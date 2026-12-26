# patches/

- `camss-fixes.patch`：给 Linux 7.4.0（sdm660-mainline）`qcom-camss` 的两处修改（GPL-2.0，对应 `drivers/media/platform/qcom/camss/camss.c` 与 `camss-vfe.c`）：
  1. `CAMSS_660` 加入 ISPIF 分配条件；
  2. `vfe_pm_domain_off()` / `vfe_pm_domain_on()` 对 `genpd_link` 判空，避免停止流时 `device_link_del(NULL)` oops。

更强的上游修复系列见 `research/camera-vfe-sof.md`（sdm660-mainline PR #270：TOP GDSC / ISPIF reset / CSIPHY rate / CSID mapping）。外放 MAX98927 的 DTS diff 见 `research/speaker-max98927.md`（未应用）。

- `wvkbd-osborn-keyboard.patch`（wvkbd 0.21 上游 `jjsullivan5196/wvkbd`，MIT）：osborn 屏幕键盘增强合并补丁，包含：
  - `--margin-bottom N`（fcitx5 候选条留白，前述补丁的超集）；
  - 新增 `Command` 键类型（`keyboard.h/.c`：`fork/execl /bin/sh -c shift_label`）；
  - 竖屏 `keys_full` 6 行（Esc/Ctr/Alt/Sup/↑↓←→/Tab 顶行、底行 ⌨ Fn , Space . Enter）、新增 `keys_fn` 层（F1–F12、Prt/Ins/Home/End/PgUp/PgDn/Del、Ctr/Alt/Sup、↻ 旋转命令键、Abc 返回、Space/Enter/⌫）、横屏 `keys_landscape` 4 行（加方向键、Tab、Fn Ctr Alt Sup ↻）；
  - `main.c`：按住空格拖动键盘（≥10px 进入拖动、floating anchor bottom-left + margin + exclusive_zone -1，空格短按照常输入空格）；
  - `drw.c`：Hyprland 下整屏布局切换不刷新修复（`wl_buffer.release` 不再改写 `ds->released`；帧回调用 `wl_surface_damage_buffer` 全缓冲 damage；帧回调 attach 前 `nanosleep(20ms)` 规避 Hyprland 竞态）。
