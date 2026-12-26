# 11 · 上游贡献格式研究（OmaMobile / sdm660-mainline）

调研时间 2026-12-26，来源为各仓库的 `AGENTS.md` / `CONTRIBUTING.md` / PR 模板 / 近期 PR 与提交。结论是：**我们的成果需要拆成几份，按不同仓库的规范分别提交**。

## A. OmaMobile（`omamobile/omamobile`，MIT）

- `CONTRIBUTING.md` `6.1 分工：
  - 内核驱动 / 绑定 / DTS → 不是本仓库，去内核仓库（`omamobile/linux-omamobile`，或 sdm660 用 `sdm660-mainline/linux`）；
  - 设备笔记/计划/descriptor/overlay → 本仓库 `device/<codename>/`（含 `device.conf`），overlays 在 `device/<codename>/overlays/`；
  - 设备支持包 → `packages/omamobile-device-<codename>/`；
  - shell / sensors / GNSS / Mesa / Hyprland → `packages/<name>/`；
  - Omarchy 改动先提上游 Omarchy，过渡放 `patches/omarchy/`；工具 → `tools/`、`bin/`。
- **bring-up 新设备**（`5`）：先在原厂 Android 上 `bin/omamobile capture <codename>-stock`（不 root 也能存 getprop/分区表/cmdline；root 后存大量 sysfs/dmesg）；**绝不把抓到的序列号、IMEI、MAC 放进仓库**。
- **内核补丁 upstream‑style**（`6.2`）：一个子系统一个分支；每 commit 一个逻辑改动，顺序 `dt-bindings:` → 驱动 → `arm64: dts:`，每个 commit 都要能编译；前缀跟 `git log --oneline <file>`（如 `arm64: dts: qcom: ...`）；commit message 写 why + 证据（原厂 DT 行号、GPL 源码、实测），72 列；PR 前跑 `scripts/checkpatch.pl --strict`、`W=1` 无新警告、`make CHECK_DTBS=y ...`、`dt_binding_check`，仓库提供 `tools/kernel-pr-check --build OUT --merge BASE`；新硬件默认 `disabled`，验证后再开；**提交者必须有本人 `Signed-off-by:`（DCO），AI 只能 `Assisted-by:`，不能签 `Signed-off-by`**。
- **本仓库提交规范**（`6.3`）：commit subject 写「区域: 什么变了」（如 `device-cheetah 0.1.15: ...`、`shell 0.1.17: ...`）；改包时 bump `version` 文件并写进 subject；body 写 why/tested，72 列，AI 协助用 `Co-Authored-By:`；每个文件带 `SPDX-License-Identifier`（自有文件 MIT；内核补丁 GPL-2.0）；文档不点名/比较其他移动 Linux 项目。
- **PR 检查**（`6.5` + `.github/pull_request_template.md`）：PR 模板包含 What and why / Device and build（`uname -r`、包版本）/ Checks（`tools/pr-check origin/main`、`tests/all`、`tests/packages`、version bump）/ On the phone（是否真机跑过、未测试项）；不要贴序列号/MAC/IMEI/SSID。CI 通过后维护者才看。
- **许可/固件**（`7`）：自有代码 MIT；内核补丁/DTS GPL‑2.0；**原厂固件/二进制绝不入库**，脚本从用户自己的 factory image 提取（`tools/extract-vendor-firmware` 模式）；只用正当许可的代码（禁止泄漏/反编译代码；协议可写文档）。
- **对 osborn 的意义**：可作为 `device/osborn/` 笔记 + `packages/omamobile-device-osborn/` 提交；但注意 OmaMobile 的共享 initramfs/storage guard 目前只认 UFS（`/sys/block/sd*`），eMMC + 单槽需要先登记（issue #1072 / `3.1 单槽约定）；内核部分 osborn 是 SDM660，更自然先走 sdm660-mainline。

## B. sdm660-mainline（`sdm660-mainline/linux`，kernel fork，分支 `sdm660-7.4.0`）

- 这是 Linux 内核树，规则即内核规则 + GitHub PR：
  - 补丁 prefix 遵循 `git log --oneline <file>`（例如 `arm64: dts: qcom: ...`、`media: qcom: camss: ...`、`ASoC: ...`）；一 patch 一个逻辑改动；`checkpatch.pl`、`W=1`、`dtbs_check`；本人 `Signed-off-by`。
  - **通过 GitHub PR 提交到 `sdm660-7.4.0`**；可参考最近合入/开放 PR 风格：
    - #297 `arm64: dts: qcom: whyred: split DTS ...`
    - #296 `ASoC: add TAS2557 and SDM660 sound card support for whyred`（外放功放 DAI link 先例）
    - #295 `input: touchscreen: add Synaptics DSX ...` / #294 `input: synaptics-rmi4: support drm_panel_follower`
    - #293 `drm/panel: tianma-td4310: add Shenchao PT060JC-04N support`
    - #270 `media: qcom: camss: SDM660 fixes (TOP GDSC, ISPIF, CSIPHY rate, CSID mapping)` ← 我们相机最需要的系列
    - #278 `SDM630, Moto X4: The audio codec on SPI and SLIMbus`
- **可直接提交的 osborn 工作**：
  1. `arm64: dts: qcom: Add Smartisan Nut Pro 2 (osborn)` + bindings 文档更新（`Documentation/devicetree/bindings/arm/qcom.yaml` 加 `smartisan,osborn`）；DTS 见 `files/dts/sdm660-smartisan-osborn.dts`；
  2. `ath10k` 侧不需要补丁（固件描述符 bit 23–25 已由驱动支持）；只需在 DTS/说明里记录 WCN3990 的 board‑2/firmware‑5 要求（固件从本机提取，不进内核树）；
  3. 外放 MAX98927：DTS 加 `sec-mi2s-dai-link` + `sec_mi2s` pinctrl（`research/speaker-max98927.md` 有完整 diff；参考已合入的 TAS2557 先例 #296）；
  4. 相机：等/复用 PR #270 的 CAMSS 系列（TOP GDSC / ISPIF / CSIPHY rate / CSID），再提交 osborn 相机 DTS 与 `imx386` 驱动（GPL-2.0，注意写上作者 Signed-off-by）。

## C. sdm660-mainline/alsa-ucm-conf（默认分支 `master`）

- 这是 alsa-ucm-conf 的 SDM660 分支（目录 `ucm/` `ucm2/`，带 `DCO.txt`、`VERSION`、`README.md`）。像上游 alsa-ucm-conf 一样提交 UCM2 配置：`ucm2/conf.d/<driver>/<driver>.conf`（这里用 `sdm660` 或卡名）+ `ucm2/Qualcomm/sdm660-osborn/HiFi.conf`；PR 描述按 README 要求附 `alsa-info.sh` 输出（验证器可以用它模拟硬件）。
- 我们的 `files/ucm2/` 就是现成内容（Earpiece/Headphones/Mic）。补上 Speaker（MAX98927）后可一起提交。

## D. sdm660-mainline/libcamera（sensor helpers / tuning）与 omamobile/linux-omamobile、omamobile/omacam

- `sdm660-mainline/libcamera`：sdm660 的 libcamera 分支（sensor helpers、tuning）；IMX386 tuning/softISP 参数、`imx386.yaml` 可往这里做（当前用的是 simple pipeline 默认 `imx386.yaml`）。
- `omamobile/linux-omamobile`（分支 `omamobile`）：另一棵内核树（主线 v7.3-rc6 + 社区移植），规则同 `CONTRIBUTING` `6.1/6.2：fork → 从 `omamobile` 拉 `omamobile-<subsystem>` 分支 → PR；设备描述符/overlays 仍归 `omamobile/omamobile`。
- `omamobile/omacam`（相机应用）：Rust+GTK，不是驱动。

## E. 提交前自查清单（对应本仓库可交付物）

- [ ] 不含任何固件/二进制/密钥/真实标识符（序列号、IMEI、MAC、SSID、密码、主机名路径）。
- [ ] 内核 DTS/补丁带 SPDX（GPL-2.0-only）、Signed-off-by，并过 `checkpatch.pl --strict` / `dtbs_check`。
- [ ] 每个文件带 SPDX；自有文件 MITNC/MIT，引用上游许可不冲突（若进 OmaMobile 仓库需改为 MIT）。
- [ ] commit 按子系统拆开（DTS / 驱动 / UCM / docs 分开），message 以 why + 实测证据为主。
- [ ] 真机测试项写清楚（哪些跑了、哪些没跑）。
- [ ] 上游固件提取脚本只写「从用户自己的原厂分区提取并映射到目标路径」，不附文件。
