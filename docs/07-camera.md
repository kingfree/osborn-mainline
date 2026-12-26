# 07 · 相机（SDM660 CAMSS + IMX386）

## 硬件

| 位置 | Sensor | 总线/地址 | 状态 |
| --- | --- | --- | --- |
| 后主摄 | **sony imx386** | CCI0 0x1a（chip id `0x0386`），4-lane，MCLK 24 MHz（tlmm32），reset tlmm48，VANA pm660l_l3 2.8 V / VDIG pm660l gpio4 / VIO pm660_l11 | 有驱动（`imx386`，来自 omamobile/linux-omamobile 思路 + Rockchip 寄存器表生成的 `imx386.bin`），能出帧 |
| 后副摄 | s5k4e8 | CCI1 | 无主线驱动 |
| 前摄 | s5k3p8sp | CCI1 | 无主线驱动 |

## 已完成

- 相机 DTB（`kx_recovery_cam.img`，当前手机 DTB 就是它；源在 `research/` 的 camera-fix 产物 / 原项目 `osborn/camera-fix/`）：camss@ca00020 + csiphy0..2 + csid0..3 + cci@ca0c000 + imx386@1a，endpoint `data-lanes = <0 1 2 3>`（传感器侧 `<1 2 3 4>`；注意 legacy 约定）。
- `qcom-camss` 补丁（`patches/camss-fixes.patch`）：
  1. `CAMSS_660` 也分配 ISPIF（原代码只给旧 SoC）；
  2. `vfe_pm_domain_off()/on()` 对 `genpd_link` 判空，避免 teardown 时 `device_link_del(NULL)` 空指针 oops。
- 模块：`imx386.ko.zst`、`v4l2-cci.ko.zst`、`i2c-qcom-cci.ko.zst`、`qcom-camss.ko.zst` 已装 `/lib/modules/7.4.0-sdm660`；`/lib/firmware/omamobile/camera/imx386.bin`。
- 拓扑（`media-ctl -p`）：`imx386 3-001a → msm_csiphy0 → msm_csid0 → msm_ispif0..3 → msm_vfe0_rdi0 → msm_vfe0_video0`；libcamera simple pipeline / `cam --list` / `omacam --list` 能识别 imx386。

## 当前问题

- 用 `cam -c 1 --capture=3 --stream role=viewfinder,width=1280,height=720`（libcamera 自动选 1920×1080 sensor mode）推流：
  - 传感器侧成功：`imx386 3-001a: streaming 1920x1080: mode_select 1, frame_count 255 -> 3 in 100 ms, mclk 24000000 Hz`；
  - CAMSS 侧失败：25 s 内无 SOF，停止时 `VFE sof timeout` / `VFE reg update timeout`，没有帧文件；
  - 之前还会触发 `device_link_del(NULL)` oops（已用 NULL 判空补丁修复），并且**推流异常/热重启后手机会卡死（能 ping 但 SSH refused 或完全无响应）→ 需硬复位**。所以相机测试要非常克制。
- `research/camera-bringup-plan.md` 是下一步计划（先测全分辨率 4032×3016 link 800 MHz、手动 media-ctl/v4l2-ctl raw 抓帧、dynamic debug 看 CSID/ISPIF/VFE 寄存器）。

## 上游现成修复（未合并，最关键线索）

**sdm660-mainline/linux PR #270**：`media: qcom: camss: SDM660 fixes (TOP GDSC, ISPIF, CSIPHY rate, CSID mapping)`（7 个补丁，分支 `m0rf30/qcom-sdm660-7.2.y-camera`，在 jasmine/tulip/whyred 测试）。我们的 `sdm660-7.4.0` 树里没有。详见 `research/camera-vfe-sof.md`：

1. **H1（最高）**：camss 节点加第 3 个 power domain **`CAMSS_TOP_GDSC`**（CSIPHY/CSID 寄存器在 top GDSC 里，`mmcc-sdm660.c` 已有该 GDSC）——疑似是 no‑SOF 的根本原因；
2. **H2**：ISPIF reset 不要删 VFE 的 genpd link（我们只做了 NULL 判空掩盖）；
3. **H3**：CSIPHY 时钟 `csiX_phy` 需要 269.333 MHz（timer clock 高于 phy 会 overflow/无帧）；
4. **H4**：CSID2/3 → VFE0/1 映射（只有用到 CSID2/3 才需要）；
5. **H5**：`vdda-supply = <&pm660_l1>`、`vdd_sec-supply = <&pm660l_l1>`（目前是 dummy regulator）。

另有后续 PR（wayne 等）处理 `IMAGE_MASTER_0_BUS_OVERFLOW` / buffer 映射；CAMSS 跑通后可能还要解决 RDI 写回（注意像素格式用 packed `SBGGR10P`）。

## 风险

- 在 SOF 问题解决前**不要反复推流**；每次测试后确认 SSH 正常再继续；测试失败后如果冷/热重启卡住，让用户硬复位（音量上+电源 20 s）。
