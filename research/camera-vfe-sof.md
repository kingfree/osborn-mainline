# SDM660 camera bring-up research — osborn / IMX386 "VFE sof timeout"

Researched 2026-12-26. Online sources only (plus read-only checks of the local 7.4.0 tree in WSL to map patches to line numbers).
Scope: why `qcom-camss ca00020.camss: VFE sof timeout` + `VFE reg update timeout` occur with IMX386 -> CSIPHY0 -> CSID0 -> ISPIF0 -> VFE0 RDI0, and the NULL deref in `vfe_pm_domain_off`.

## TL;DR — what is actually going on

1. **The most important finding**: the upstream sdm660-mainline camera work (Nov–Dec 2026) is a 7-patch CAMSS series, **PR #270 "media: qcom: camss: SDM660 fixes (TOP GDSC, ISPIF, CSIPHY rate, CSID mapping)"**, https://github.com/sdm660-mainline/linux/pull/270
   - Author branch (used below for per-patch links): https://github.com/sdm660-mainline/linux/tree/m0rf30/qcom-sdm660-7.2.y-camera
   - It is **not merged** into sdm660-mainline `sdm660-7.4.0` / `master` (checked 2026-12-26: `camss` path history on those branches stops at Oct 2026, and `torvalds/linux master` still has the unfixed `csiphy_res_660`, the old ISPIF allocation condition, and old `camss_pm_domain_on/off`).
   - Reported as tested on Xiaomi jasmine (IMX376/IMX486) and tulip (S5K2L7/OV02A10/S5K3T1): 29.3–29.9 fps raw yavta, repeated start/stop, no oops.
2. **Two of the three "sof timeout / teardown oops" causes are still unfixed in our local 7.4.0 tree**:
   - **Missing CAMSS TOP GDSC (3rd power domain) on the camss node** — CSIPHY/CSID registers are in the `camss_top` GDSC; with only VFE0/VFE1 GDSCs the branch "gets stuck off" (commit message), so CSIPHY never delivers data and no SOF ever reaches VFE. Our driver's `camss_configure_pd()` already supports a 3rd block-wide domain (it attaches the last power-domain when `genpd_num > vfepd_num`).
   - **ISPIF reset steals/deletes the VFE's genpd device link** — `ispif_reset()` calls `camss_pm_domain_on/off()`, which uses the VFE pm-domain hw_ops and touches `vfe->genpd_link`. This both (a) clears the VFE's link while VFE is powering/streaming and (b) is exactly the teardown oops (`vfe_pm_domain_off -> device_link_del(NULL)`). Our local `camss-vfe.c` has a local NULL guard in `vfe_pm_domain_off`, but that only hides the oops; the link is still wrongly dropped.
3. Also apply the CSIPHY clock fix (csiX_phy rate table is `{0}` in our tree, and `timer_clk_rate` gets overwritten by the last rate-programmed clock) and (for completeness) the CSID2/3→VFE mapping patch.
4. Note: `"VFE sof timeout"` / `"VFE reg update timeout"` are printed **only in `vfe_disable_output()` at stream STOP** (camss-vfe-gen1.c lines 50/64, 500 ms waits each). In our log the stop happened ~25 s after stream start, so these lines mean **no SOF/reg-update interrupt arrived during the whole streaming period** — the teardown messages are a symptom, not the failure point.
5. Keep the DTS lane conventions as they are: camss **port endpoint `data-lanes = <0 1 2 3>`** (0-based, legacy CSIPHY 3ph-1.0 ops), **sensor endpoint `data-lanes = <1 2 3 4>`** (MIPI-1-based). This exact combination is what the working jasmine and clover DTS patches use. Changing the camss side to `<1 2 3 4>` causes the "invalid data-lane 4" error. (Upstream commit ba5752445d "Use data-lanes starting at 1 for new CSIPHY mode" applies only to new PHY-API devices, not to CAMSS_660's legacy 3ph-1.0 ops.)

---

## 1. The SDM660 mainline camera patchset (PR #270) — exact commits

Repo: `sdm660-mainline/linux`, commits from branch `m0rf30/qcom-sdm660-7.2.y-camera` (the same content as PR #270 and included in PR #267's head). Patch URLs are `https://github.com/sdm660-mainline/linux/commit/<sha>.patch`.

| # | SHA | Subject | What it does / why |
|---|-----|---------|--------------------|
| 1 | `29e15573f6` | dt-bindings: media: qcom,sdm660-camss: add vdd_sec supply | documents `vdd_sec-supply` (PM660L LDO1 / 0.925 V on reference designs, as in downstream DT) |
| 2 | `e8c6bb56fb` | dt-bindings: media: qcom,sdm660-camss: document the CAMSS top GDSC | allows 2 or 3 power-domains; 3rd = CAMSS top GDSC (parent of VFE0/VFE1 GDSCs, powers whole block) |
| 3 | `6cbf8234be` | arm64: dts: qcom: sdm630: add CAMSS TOP GDSC to camss | `sdm630.dtsi`: camss `power-domains = <&mmcc CAMSS_VFE0_GDSC>, <&mmcc CAMSS_VFE1_GDSC>, <&mmcc CAMSS_TOP_GDSC>;` — commit msg: "CSIPHY enables camss_top_ahb before any VFE GDSC is on, and the branch gets stuck off. Pass CAMSS_TOP_GDSC as the third power domain so that camss attaches it as the block-wide domain, which keeps the CSIPHY and CSID registers powered." |
| 4 | `d21378c799` | media: qcom: camss: don't share the VFE device link with ISPIF reset | replaces `camss_pm_domain_on/off()` body with `pm_runtime_resume_and_get(vfe->genpd)` / `pm_runtime_put_sync(vfe->genpd)` so ISPIF reset never touches `vfe->genpd_link`. Commit message has the exact oops: `device_link_put_kref+0x18` <- `vfe_pm_domain_off+0x38` <- `vfe_put+0xd8`. Must go **before** patch 5. |
| 5 | `7836623387` | media: camss: Allocate ISPIF on SDM660 | adds `CAMSS_660` to ISPIF allocation + makes `ispif_reset()` release VFE0/VFE1 domains on later failure (`goto err_vfe1_off`). Commit msg: without ISPIF, "CSID outputs go straight to the VFE RDIs, nothing reaches the VFE and every capture times out with 'VFE sof timeout'." |
| 6 | `7083263ebe` | media: camss: Fix CSIPHY clock rate selection on SDM660 | in `csiphy_set_clock_rates()`: only record `timer_clk_rate` for the clock whose name contains "timer" (`strstr(clock->name, "timer")`), and program each clock with its own `round_rate`; in `csiphy_res_660[]` give `csi{0,1,2}_phy` a rate table `{ 269333333 }` instead of `{ 0 }`. Fixes `4863b93cfd2d` ("Set rate on csiX_phy clock on SDM630/660", which warns that failing to set csiX_phy >= timer produces PHY overflows / no frame). |
| 7 | `7bc1c5ef08` | media: camss: Map CSID2 and CSID3 to available VFEs on SDM660 | `vfe_parent_id()`: on CAMSS_660, `id >= vfe_num` -> `id % vfe_num`, used in `vfe_parent_dev_ops_get/put/get_base_address`. SDM660 has 4 CSIDs, 2 VFEs; CSID2/3 statically wired to VFE0/1. Not needed for CSID0 but needed for CSID2/3 (and harmless). |

### Related follow-up PRs (sensor/DTS, same authors)

- **PR #267 "IMX376/IMX486 drivers, DW9763 binding, jasmine cameras"** — https://github.com/sdm660-mainline/linux/pull/267
  - jasmine DTS (from downstream camera DT): IMX376 on CCI0 0x1a / CSIPHY0; IMX486 on CCI1 0x10 / CSIPHY1; front IMX376 on CCI1 / CSIPHY2.
  - Testing notes: `CONFIG_I2C_QCOM_CCI=m`, `CONFIG_VIDEO_IMX486=m`, `CONFIG_DW9768=m`, `CONFIG_EEPROM_AT24=m`; libcamera needs system DMA heap (CMA too small) + user in `video` group:
    `echo 'SUBSYSTEM=="dma_heap", KERNEL=="system", GROUP="video", MODE="0660"' > /etc/udev/rules.d/70-dma-heap.rules`
    `cam -l`; `cam -c 1 -s role=viewfinder --capture=40 --file=/tmp/cam-#.ppm`
  - Results: raw yavta IMX376 2592x1940 @29.9 fps, IMX486 4032x3016 @29.7 fps; "streams stop and restart without an oops".
- **PR #264 "Add camera support for whyred"** — https://github.com/sdm660-mainline/linux/pull/264 (S5K2L7/S5K5E8 + the shared camss fixes; discussion includes the whyred/tulip cross-checks, sensor driver pitfalls: PIXEL_RATE = link rate, runtime PM ops via SET_RUNTIME_PM_OPS, reset timing 10–12 ms too short for S5K5E8, CAM_VDIG GPIO needed or CCI hangs).
- **PR #259 OV13855 on Xiaomi Mi Pad 4 (clover)** — https://github.com/sdm660-mainline/linux/pull/259 (raw 4224x3136 frames captured on 7.0.14-sdm660 with the same `data-lanes = <0 1 2 3>` on camss / `<1 2 3 4>` on sensor; uses bring-up module params for power sequencing).
- **M0Rf30/linux PR #3** — https://github.com/M0Rf30/linux/pull/3 — IMX376 through the generic MIPI CCS driver on SDM660 (four camss fixes for multi-subdev sensors: don't call s_stream on every subdev upstream of the bound one; get link freq/pixel clock from the subdev bound to CAMSS, not the pixel array). Not required for our single-subdev IMX386 driver, but useful reference for link-freq handling.
- **cheip-os (Xiaomi Mi 6X "wayne", SDM660, 7.2.15-sdm660 + PR #270 fixes ported)** — https://github.com/DevHamid/cheip-os/pull/19 (patch `0007-media-qcom-camss-fix-streaming-on-sdm660.patch` ported from PR #270), and the real-hardware follow-ups:
  - https://github.com/DevHamid/cheip-os/pull/35 — capture-script pitfalls: CAMSS creates all cross-links (csiphy→csid→ispif→VFE RDI) at probe; only the four links of the chosen path must be enabled. Sensor clamps format; set format along the chain to the clamped size. Pixel format for `SBGGR10_1X10` on VFE RDI is `V4L2_PIX_FMT_SBGGR10P` (packed 10-bit, fourcc `pBAA`), not `V4L2_PIX_FMT_SBGGR10`/`BG10`; `SRGGB10_1X10` maps to `SRGGB10P` (`pRAA`).
  - https://github.com/DevHamid/cheip-os/pull/41 — after the SOF works, next real issue on SDM660: VFE ISR shows `RDIn_SOF` at ~30 fps plus `IMAGE_MASTER_0_BUS_OVERFLOW` on every frame, never PING_PONG/COMPOSITE_DONE, streamoff hits `VFE halt timeout`; "the frame write path (write master / VBIF / buffer mapping) needs a driver fix". Keep this in mind: getting SOF does not equal getting frames.

---

## 2. Prioritized hypotheses / fixes for osborn

### H1 (highest): add CAMSS_TOP_GDSC as 3rd power domain + real vdda/vdd_sec supplies

Evidence:
- PR #270 patch 3 (`6cbf8234be`): TOP GDSC needed to keep CSIPHY/CSID registers powered; `camss_configure_pd()` treats a power domain beyond the VFE ones as the block-wide domain and `device_link_add(... DL_FLAG_PM_RUNTIME | DL_FLAG_RPM_ACTIVE)`s it while CAMSS runtime-PM is active.
- Downstream Smartisan DT (`sdm660-camera.dtsi`, https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/sdm660-camera.dtsi) powers **every** block from the top GDSC:
  - `qcom,csiphy-v3.5`: `gdscr-supply = <&gdsc_camss_top>`; clock rates: `csi_src_clk = 310000000`, `csiphy_timer_src_clk = 269333333`, `csiphy_clk_src = 200000000`.
  - `qcom,csid-v5.0`: `gdscr-supply = <&gdsc_camss_top>`, `vdd_sec-supply = <&pm660l_l1>` (925000 uV), `qcom,mipi-csi-vdd-supply = <&pm660_l1>` (1.2 V).
  - `qcom,ispif-v3.0`: `camss-vdd-supply = <&gdsc_camss_top>`, `vfe0-vdd-supply = <&gdsc_vfe0>`, `vfe1-vdd-supply = <&gdsc_vfe1>`.
  - `qcom,vfe48`: `vdd-supply = <&gdsc_vfe0>`, `camss-vdd-supply = <&gdsc_camss_top>`.
- Local 7.4.0 tree: `drivers/clk/qcom/mmcc-sdm660.c` has `camss_top_gdsc` (gdscr 0x34a0, index 3), `camss_vfe0_gdsc` (index 4), `camss_vfe1_gdsc` (index 5); `include/dt-bindings/clock/qcom,mmcc-sdm660.h`: `CAMSS_TOP_GDSC 3`, `CAMSS_VFE0_GDSC 4`, `CAMSS_VFE1_GDSC 5`.
- Local 7.4.0 `sdm630.dtsi` camss still has only the two VFE domains (lines ~2112–2113) and `cci` already uses `<&mmcc CAMSS_TOP_GDSC>` (line ~2143); `camss_probe()` already allocates ISPIF for CAMSS_660 in our tree (`camss.c` ~line 5450) but the reset/device-link fixes are absent.

Exact DTS changes for `osborn-camera.dts` (`camss@ca00020`):
```dts
camss@ca00020 {
    compatible = "qcom,sdm660-camss";
    ...
    /* was: power-domains = <&mmcc CAMSS_VFE0_GDSC>, <&mmcc CAMSS_VFE1_GDSC>; */
    power-domains = <&mmcc CAMSS_VFE0_GDSC>,
                    <&mmcc CAMSS_VFE1_GDSC>,
                    <&mmcc CAMSS_TOP_GDSC>;
    /* new: same rails the downstream CSID uses */
    vdda-supply = <&pm660_l1>;      /* 1.2 V, downstream "qcom,mipi-csi-vdd-supply" */
    vdd_sec-supply = <&pm660l_l1>;  /* 0.925 V, downstream vdd_sec-supply */
    ...
};
```
- In the decompiled DTB (phandle numbering): current `power-domains = <0x02 0x04 0x02 0x05>; 0x02 = mmcc` -> becomes `<0x02 0x04 0x02 0x05 0x02 0x03>`.
- Decompiled regulator nodes: the PM660L l1 (max 0xe1d48 = 925000) is the `l1` at line 418 (phandle 0x39); the PM660 l1 (0x118c30–0x1312d0 = ~1.15–1.25 V) is the `l1` at line 509 (phandle 0x52). Prefer using your real source DTS labels (`pm660_l1`, `pm660l_l1`) and double-check with `regulator-name`/voltages.
- Why this matters for the observed failure: without the TOP GDSC the CSIPHY/CSID register block is not kept powered when `camss_top_ahb` is enabled, so CSIPHY never receives/forwards MIPI data and VFE sees no SOF; the two stop-time prints are then the only visible symptom. Note `camss_configure_pd()` requires `genpd_num (3) > vfepd_num (2)`; `sdm660_resources` has no `pd_name`, so the "legacy magic index" picks the last entry = the TOP GDSC, exactly as intended.

Verification after this change: `/sys/kernel/debug/pm_genpd/pm_genpd_summary` (or `/sys/kernel/debug/devices_deferred` etc.) should show `camss_top` on with a device link from `ca00020.camss` while streaming; no `VFE sof timeout` on stop.

### H2 (high, fixes the teardown oops and likely streaming too): ISPIF reset must not touch `vfe->genpd_link`

- Apply **patch 4 `d21378c799`** ("don't share the VFE device link with ISPIF reset") before/with patch 5. Local 7.4.0 `drivers/media/platform/qcom/camss/camss.c` lines ~4587–4606 still have the old bodies (`vfe->res->hw_ops->pm_domain_on/off(vfe)`). The upstream replacement (verbatim from https://github.com/sdm660-mainline/linux/commit/d21378c799.patch) is:
```c
int camss_pm_domain_on(struct camss *camss, int id)
{
	struct vfe_device *vfe;
	int ret;

	if (id >= camss->res->vfe_num)
		return 0;

	vfe = &camss->vfe[id];
	if (!vfe->genpd)
		return 0;

	ret = pm_runtime_resume_and_get(vfe->genpd);
	return ret < 0 ? ret : 0;
}

void camss_pm_domain_off(struct camss *camss, int id)
{
	struct vfe_device *vfe;

	if (id >= camss->res->vfe_num)
		return;

	vfe = &camss->vfe[id];
	if (vfe->genpd)
		pm_runtime_put_sync(vfe->genpd);
}
```
(Same code shape as our tree, applies directly.)
- Local `camss-ispif.c` `ispif_reset()` (lines ~321–350) also lacks the error-path unwind from patch 5 (`goto err_vfe1_off` / `err_vfe0_off`); apply that hunk too (local `camss.c` already has `CAMSS_660` in the ISPIF allocation condition, so only the `ispif.c` part of `7836623387` is still needed for us).
- Local `camss-vfe.c` `vfe_pm_domain_off()` contains a local guard (`if (!vfe->genpd || !vfe->genpd_link) return;`, comment mentions `device_link_put_kref`). It matches the oops signature (`vfe_pm_domain_off+0x30 -> device_link_put_kref+0x18`), but the real bug is that `ispif_reset()` calls `camss_pm_domain_off()` while the VFE owns the link: `device_link_add()` returns the existing VFE link, then ISPIF's off drops it and clears `genpd_link`, so the VFE continues streaming without its genpd link (and later `vfe_put()` hits NULL/invalid link). Patch 4 removes that entire class.

### H3 (high, cheap): CSIPHY clock rate selection

Apply **patch 6 `7083263ebe`**, adapted to 7.4.0:
- In `camss-csiphy.c` the function was renamed to `csiphy_set_clock_rates_legacy()` (lines ~137–196 in local tree). Same bug code: `csiphy->timer_clk_rate = round_rate; ret = clk_set_rate(clock->clk, csiphy->timer_clk_rate);`. Change to:
```c
if (strstr(clock->name, "timer"))
    csiphy->timer_clk_rate = round_rate;

ret = clk_set_rate(clock->clk, round_rate);
```
- In `camss.c` `csiphy_res_660[]` (lines ~808–875): give `csi{0,1,2}_phy` the rate table `{ 269333333 }` instead of `{ 0 }` (the 5th `.clock_rate` entry, alongside `csiphyN_timer`'s `{ 100000000, 200000000, 269333333 }`).
- Why: upstream `4863b93cfd2d` says csiX_phy must be >= the timer clock or the PHY overflows and outputs no frame/partial frames. Our tree currently never sets csiX_phy (rate table 0) and, because both clocks matched `rate_set`, `timer_clk_rate` could end up as the last programmed clock's rate, corrupting the settle-count computation. Downstream uses csi_src 310 MHz, timer 269.333 MHz, csiphy clk 200 MHz. With our DT link-frequencies 400/800 MHz, `link_freq/4 + margin` selects 200 MHz (400M) or 269.333 MHz (800M) from the timer table; the fix makes csiX_phy explicitly 269.333 MHz and the settle calculation use the timer's rate.

### H4 (medium, only for CSID2/3): CSID→VFE mapping

Apply **patch 7 `7bc1c5ef08`** to local `camss.c` (`vfe_parent_dev_ops_get/put/get_base_address` at ~4632–4665) — on CAMSS_660 add `id = id % camss->res->vfe_num` when `id >= vfe_num`. Not required for our CSID0→VFE0 path, but needed if any camera uses CSID2/3 (front/sensor1 could).

### H5 (medium): dummy regulators

Our dmesg shows `supply vdda not found, using dummy regulator` and `supply vdd_sec not found` for each of the 4 CSIDs. The downstream DT explicitly supplies `vdd_sec = pm660l_l1 (0.925 V)` and `mipi-csi-vdd = pm660_l1 (1.2 V)` to CSID. Add `vdda-supply` / `vdd_sec-supply` to the camss node as in H1. (CSIPHY/VFE in 660 resources have `.regulators = {}`, so only CSID needs them.)

### H6 (not a bug, don't chase): sensor link / data-lanes / version choices

- **data-lanes**: keep camss endpoint `<0 1 2 3>` and sensor endpoint `<1 2 3 4>`; this is identical to working jasmine (`sdm660-xiaomi-jasmine.dts` rear IMX376/IMX486, 4 lanes) and clover OV13855 patches. The `invalid data-lane 4` earlier was from putting 1-based lanes on the camss side.
- **link-frequencies**: our DT lists 400 MHz and 800 MHz on both endpoints; sensor must report a link_freq from that list (imx386 driver checks `imx386_check_link_freqs()`); CSIPHY picks the timer clock from link_freq/4.
- **Ops/versions**: SDM660 resources use `csiphy_ops_3ph_1_0` (CSIPHY v3.5 downstream), `csid_ops_4_7` (CSID v5.0 downstream), `vfe_ops_4_8` (VFE48 downstream), `ispif` with `clock_for_reset = vfe0, csi_vfe0, vfe1, csi_vfe1`. These match downstream block versions; no "CSID 3.5 vs 4.7" mismatch on sdm660 (the gen2/CSID-340 RDI1/RDI2 fixes upstream, commits 618765634c/cc1c35619c, are for different CSID cores and not needed for RDI0/VC0 on csid-ops-4-7).
- **Sensor side**: our IMX386 driver reports frames generated (frame_count increments, mclk 24 MHz, frame_length 4728, exposure 4712) — power/reset/MCLK/I2C are working; the missing piece is the CAMSS receive path. Optional sanity: test pattern via `V4L2_CID_TEST_PATTERN` still needs CSIPHY/CSID/VFE working.
- **CCI**: downstream wiring matches ours (`qcom,msm8996-cci` at 0xca0c000, assigned clocks 80.8 MHz/37.5 MHz, power-domains <&mmcc CAMSS_TOP_GDSC>, i2c-bus@0 0x1a) — sensor probes, so CCI is fine.

---

## 3. Suggested order of work (local 7.4.0 tree)

1. **DTS**: add third `power-domains` entry `<&mmcc CAMSS_TOP_GDSC>` to `camss@ca00020`, plus `vdda-supply = <&pm660_l1>` and `vdd_sec-supply = <&pm660l_l1>` (H1/H5). Rebuild DTB.
2. **camss.c**: apply patch 4 (`d21378c799`, runtime-PM-based `camss_pm_domain_on/off`) and patch 7 (`7bc1c5ef08`, CSID→VFE mapping). **camss-ispif.c**: apply patch 5's `ispif_reset()` unwind hunk (`7836623387`). (ISPIF allocation for CAMSS_660 is already present locally.)
3. **camss-csiphy.c / camss.c**: apply patch 6 (`7083263ebe`) adapted to `csiphy_set_clock_rates_legacy()` + csiX_phy rate table `{ 269333333 }`.
4. Keep the local `vfe_pm_domain_off()` NULL guard (harmless; or keep as defense in depth).
5. Rebuild modules/DTS, boot, capture, check:
   - `dmesg | grep -E 'camss|imx386|vfe|csid|csiphy'` — no `VFE sof timeout` / `VFE reg update timeout` on stop (these only print on stream stop, so stop the stream to test).
   - `/sys/kernel/debug/clk/clk_summary | grep -E 'csi0|csiphy0'` — csi0_phy and csiphy0_timer at 269.333 MHz or the timer rate picked from link_freq.
   - `/sys/kernel/debug/pm_genpd/pm_genpd_summary` — `camss_top` on while streaming.
   - Enable only the 4 path links in media-ctl before streaming (PR #35 note; avoid VFE wedging on failed stream: "a failed stream wedges the VFE until unbind/bind").
6. If SOF now arrives but capture still fails with `IMAGE_MASTER_0_BUS_OVERFLOW` / never PING_PONG (cheip-os wayne PR #41 on the same PR #270 base), that is a separate VFE write-master/VBIF/buffer-mapping problem, not the SOF-timeout issue.

---

## 4. Downstream Smartisan kernel (osborn) camera wiring vs our mainline DTS

Source: https://github.com/anrui2032/android_kernel_smartisan_sdm660 (branch `lineage-18.1`, arch/arm/boot/dts/qcom):
`osborn-sdm660-qrd.dts` includes **`oscar-camera.dtsi`**; camera controllers are in `sdm660-camera.dtsi`.
- `arch/arm/boot/dts/qcom/oscar-camera.dtsi`: https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/oscar-camera.dtsi
- `arch/arm/boot/dts/qcom/sdm660-camera.dtsi`: https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/sdm660-camera.dtsi

| Item | Downstream (oscar-camera.dtsi) | Our mainline DTS | Match? |
|---|---|---|---|
| Main rear camera@0 | `qcom,cci-master = <0>`, `qcom,csiphy-sd-index = <0>`, `qcom,csid-sd-index = <0>` | CCI i2c-bus@0 / 0x1a, CSIPHY0, CSID0 | yes |
| MCLK0 pin | `CAMIF_MCLK0` = tlmm 32, `MCLK0_CLK_SRC`/24 MHz | `clocks = <&mmcc CAMSS_MCLK0_CLK>` (phandle index 0x50), assigned 24 MHz | yes (sensor generates frames) |
| Reset | tlmm 48 active (no invert) | `reset-gpios = <&tlmm 48 GPIO_ACTIVE_LOW>` (0x30 = 48) | same pin; polarity differs in DT (downstream uses raw gpio + table flags), verify if relevant — sensor ACKs and streams, so OK |
| VANA / VDIG / VIO | `cam_v_custom2 = pm660l_l3 (2.8 V)`, `gpio-vdig = pm660l_gpios 4`, `cam_vio = pm660_l11 (1.78–1.95 V)` | `vana = l3 (0x83)`, `vdig = cam_vdig0 fixed 1.2 V on pm660l gpio4 (0x35 4)`, `vif = l11 (0x5a)` | yes |
| Rear2 (camera@1) | CSIPHY1/CSID1, MCLK3 (tlmm 35), reset tlmm 46, VANA tlmm 51, VDIG pm660l gpio5, VIO pm660_l18 (1.8 V), CCI1 0x10-ish | not described in mainline DTS | for later |
| Front (camera@2) | CSIPHY2/CSID2, MCLK1 (tlmm 33), reset tlmm 47, VDIG tlmm 50, VIO pm660_l11, CCI1 | not described | for later |
| CSIPHY0 | `qcom,csiphy-v3.5`; `gdscr-supply = &gdsc_camss_top`; csi_src 310 MHz, csiphy_timer 269333333, csiphy_clk_src 200000000 | mainline csiphy_res_660: csiphy_ops_3ph_1_0, timer table 100/200/269.333 MHz, csiX_phy rate table {0} | **needs patch 6** |
| CSID0 | `qcom,csid-v5.0`; `gdscr-supply = &gdsc_camss_top`; `vdd_sec-supply = &pm660l_l1` 925 mV; `qcom,mipi-csi-vdd-supply = &pm660_l1` 1.2 V | `csid_ops_4_7`, regulators "vdda"+"vdd_sec" -> dummy | **add supplies (H5)** |
| ISPIF | `qcom,ispif-v3.0`; camss-vdd = gdsc_camss_top; vfe0/1-vdd = gdsc_vfe0/1 | ispif_res_660 + CAMSS_660 allocation (patched locally); reset bug remains | **patch 4 + 5 hunk** |
| VFE0 | `qcom,vfe48`; vdd = gdsc_vfe0, camss-vdd = gdsc_camss_top; vfe_clk_src 404/480/576 MHz | vfe_ops_4_8; has_pd true; clock rates 120..576 MHz | ops match |
| CAMSS top GDSC | csiphy/csid/ispif/vfe all reference `gdsc_camss_top` | camss node only lists VFE0+VFE1 GDSCs | **add CAMSS_TOP_GDSC (H1)** |

Also note the downstream tree has no `imx386` camera sensor driver or "imx386" string in the file tree (checked the lineage-18.1 tree listing); the sensor source is external/omamobile (our custom driver). So the downstream DTS is the authoritative wiring reference and confirms pm660l_l1/pm660_l1 usage and the top GDSC dependency.

---

## 5. libcamera / userspace notes (SDM660)

- sdm660-mainline's libcamera fork has **PR #1 "SDM660 sensors: camera sensor helpers and properties"** — https://github.com/sdm660-mainline/libcamera/pull/1 (branch https://github.com/M0Rf30/libcamera/tree/sdm660-sensors): adds `CameraSensorHelper` (SMIA gain model for Sony IMX376/IMX486, exposure margin 10) and `CameraSensorProperties` (unit cell size, test pattern modes) for imx376, imx486, ov02a10, s5k2l7, s5k3t1, s5k5e8. There is **no IMX386 entry** yet — implement the equivalent helper/properties for `imx386` (Sony SMIA gain model; our driver uses analogue gain 0.. / digital gain 0x100; check its gain formula) if using the simple pipeline.
- Our cam2.log warnings from `camera_sensor_legacy.cpp` ("Recommended V4L2 control 0x009a0922 not supported", "The sensor kernel driver needs to be fixed", "Failed to retrieve the camera location", "Rotation control not available") are the standard libcamera sensor driver requirements: the driver should expose `V4L2_CID_CAMERA_SENSOR_LOCATION` and `V4L2_CID_CAMERA_SENSOR_ROTATION` (via `v4l2_fwnode_device_parse` + orientation/rotation DT props, which the custom IMX386 driver already calls). They are warnings, not the cause of the timeout; but adding `orientation`/`rotation` DT properties (jasmine: `orientation = <1>; rotation = <270>;`) and the controls silences them.
- Pipeline requirements for simple pipeline + CAMSS on SDM660 (from PR #267/#35 testing):
  - sensor: `V4L2_CID_LINK_FREQ` (from DT `link-frequencies`), `V4L2_CID_PIXEL_RATE`, exposure/gain/test-pattern controls, `V4L2_CID_HBLANK`/`VBLANK` (frame duration range comes from these; our log shows Frame durations 8333–462021 us so they exist).
  - Media bus format must match along the whole chain (`SRGGB10_1X10` / `SBGGR10_1X10` etc.); CAMSS VFE RDI outputs packed 10-bit `V4L2_PIX_FMT_S*P` formats (`formats_rdi_8x96` in camss-vfe.c: SBGGR10_1X10 -> `V4L2_PIX_FMT_SBGGR10P`, SRGGB10_1X10 -> `SRGGB10P`), not the 2x8 pad-high `V4L2_PIX_FMT_SBGGR10` (`BG10`) — see PR #35.
  - Only enable the 4 links of the active path; libcamera sets formats itself, but raw `yavta`/`v4l2-ctl` scripts must propagate the sensor-clamped size.
  - libcamera needs system DMA heap (CMA too small on these phones) and `video` group access.
- `cam -l` / `cam -c 1 -s role=viewfinder --capture=40 --file=/tmp/cam-#.ppm` was the working invocation on jasmine.

---

## 6. Source index

- PR #270 (main camss fixes): https://github.com/sdm660-mainline/linux/pull/270
  - patches: https://github.com/sdm660-mainline/linux/commit/d21378c799.patch , `7836623387.patch`, `7083263ebe.patch`, `7bc1c5ef08.patch`, `6cbf8234be.patch`, `e8c6bb56fb.patch`, `29e15573f6.patch`
  - branch: https://github.com/sdm660-mainline/linux/tree/m0rf30/qcom-sdm660-7.2.y-camera
- PR #267 jasmine cameras: https://github.com/sdm660-mainline/linux/pull/267 ; jasmine DTS: https://github.com/sdm660-mainline/linux/blob/m0rf30/qcom-sdm660-7.2.y-camera/arch/arm64/boot/dts/qcom/sdm660-xiaomi-jasmine.dts ; sdm630.dtsi: https://github.com/sdm660-mainline/linux/blob/m0rf30/qcom-sdm660-7.2.y-camera/arch/arm64/boot/dts/qcom/sdm630.dtsi
- PR #264 whyred cameras: https://github.com/sdm660-mainline/linux/pull/264
- PR #259 clover OV13855: https://github.com/sdm660-mainline/linux/pull/259
- M0Rf30/linux PR #3 IMX376 + CCS: https://github.com/M0Rf30/linux/pull/3
- libcamera SDM660 sensors PR: https://github.com/sdm660-mainline/libcamera/pull/1
- upstream commit 4863b93cfd2d (csiX_phy clock on SDM630/660): https://github.com/torvalds/linux/commit/4863b93cfd2d
- upstream commit ba5752445d (data-lanes starting at 1 for new CSIPHY mode): https://github.com/torvalds/linux/commit/ba5752445d
- cheip-os wayne camera evidence: https://github.com/DevHamid/cheip-os/pull/41 , https://github.com/DevHamid/cheip-os/pull/35 , https://github.com/DevHamid/cheip-os/pull/19
- Smartisan downstream: https://github.com/anrui2032/android_kernel_smartisan_sdm660/tree/lineage-18.1/arch/arm/boot/dts/qcom (oscar-camera.dtsi, sdm660-camera.dtsi, osborn-sdm660-qrd.dts)
- Local read-only checks: `/home/mei/osborn-build/linux` drivers/media/platform/qcom/camss/camss.c, camss-csiphy.c, camss-ispif.c, camss-vfe.c, camss-vfe-gen1.c; drivers/clk/qcom/mmcc-sdm660.c; include/dt-bindings/clock/qcom,mmcc-sdm660.h; arch/arm64/boot/dts/qcom/sdm630.dtsi.
