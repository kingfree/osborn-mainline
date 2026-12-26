# patches/

- `camss-fixes.patch`：给 Linux 7.4.0（sdm660-mainline）`qcom-camss` 的两处修改（GPL-2.0，对应 `drivers/media/platform/qcom/camss/camss.c` 与 `camss-vfe.c`）：
  1. `CAMSS_660` 加入 ISPIF 分配条件；
  2. `vfe_pm_domain_off()` / `vfe_pm_domain_on()` 对 `genpd_link` 判空，避免停止流时 `device_link_del(NULL)` oops。

更强的上游修复系列见 `research/camera-vfe-sof.md`（sdm660-mainline PR #270：TOP GDSC / ISPIF reset / CSIPHY rate / CSID mapping）。外放 MAX98927 的 DTS diff 见 `research/speaker-max98927.md`（未应用）。
