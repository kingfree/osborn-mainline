# Camera (IMX386 on osborn) - status, offline analysis, next-session plan

## Current state (~19:05, 2026-12-26)
- Phone: mainline 7.4.0-sdm660 #2, booted via self-signed recovery image on mmcblk1p10
  (kernel #2 + osborn-camera.dtb + persist initramfs). Camera DTB is flashed and boots Arch.
- Modules on phone rootfs: i2c_qcom_cci.ko.zst, v4l2-cci.ko.zst, imx386.ko.zst,
  /lib/firmware/omamobile/camera/imx386.bin, qcom-camss.ko.zst (FIRST patched build:
  ISPIF for CAMSS_660 only; md5 9257eb1d2c84fccf96da107cc778f68c).
- NEW offline build (NOT pushed yet): ~/osborn-work/camera-fix/qcom-camss.ko.zst
  (+ Windows backup osborn/camera-fix/qcom-camss.ko.zst), sha256
  e10729b3ead14531beaaba62b0c3b897ee366645fc6e627afe9a41d4bd6aa880
  contains:
    * camss.c: CAMSS_660 allocated ISPIF -> graph
      imx386 -> csiphy0 -> csid0 -> ispif0..3 -> vfe0_rdi0 -> video2
    * camss-vfe.c: vfe_pm_domain_off() guards NULL genpd_link (fixes teardown oops
      device_link_put_kref NULL deref); vfe_pm_domain_on() checks IS_ERR_OR_NULL.
- Topology / libcamera:
    media-ctl: imx386 3-001a (SRGGB10_1X10 4032x3016) -> msm_csiphy0 -> msm_csid0
               -> msm_ispif0..3 -> msm_vfe0_rdi0 -> msm_vfe0_video0 (/dev/video2)
    omacam --list: main 1.00x /base/soc@0/cci@ca0c000/i2c-bus@0/camera@1a (imx386)
    cam -l: 1: 'imx386' ... pipeline handler simple; tuning imx386.yaml present.
- Hardware: IMX386 rear main (CCI master 0, 0x1a); S5K3P8SP front & S5K4E8 rear aux
  (CCI master 1, no mainline drivers yet).
- Streaming tests so far (both FAILED to capture, sensor side OK):
  1) 18:19 direct csid->vfe (before ISPIF fix): sensor streamed 1920x1080,
     VFE SOF timeout, no frames.
  2) 18:50 with ISPIF build (old module, no genpd guard):
     cam -c 1 --capture=3 --file=/tmp/cam-img-#.ppm --stream role=viewfinder,width=1280,height=720
     libcamera chose sensor mode 1920x1080 (link_freq 400 MHz).
     dmesg: imx386 streaming 1920x1080: mode_select 1, frame_count 255 -> 3 in 100 ms,
     mclk 24000000 Hz; frame_length 4728, exposure 4712, again 0, dgain 0x100.
     At timeout (25s): "VFE sof timeout", "VFE reg update timeout", imx386 stopping
     frame_count 5 -> NO SOF/RDI data ever reached VFE.
     Then cam exit -> kernel Oops NULL deref in
       vfe_pm_domain_off -> device_link_del(NULL) -> device_link_put_kref
       (via vfe_set_power <- v4l2_pipeline_pm_put <- video_unprepare_streaming)
     because camss_configure_pd() returns early when genpd_num (2) == vfepd_num (2),
     so camss->genpd_link is NULL while vfe->genpd is attached by id 0/1.
     (Fixed by guard in new module.)
- Warm reboot after the oopsed state led to ping-only / SSH refused; hard reset fixes.

## Offline analysis of no SOF
- Sensor firmware imx386.bin built from Rockchip tables:
  modes 4032x3016 (link 800M), 4032x2256 (800M), 1920x1080 (400M).
  All tables write 0x0114=0x03 (4-lane MIPI). 1080p PLL regs differ.
  Rockchip comment on 4032x2256: "IMX386LQR All-pixel scan CSI-2_4lane 24Mhz
  AD:10bit Output:10bit 1600Mbps Master Mode 60fps".
- CSIPHY ops_3ph_1_0 legacy path: gen1_config_lanes uses data[i].pos*2 (LN0/2/4/6)
  and clock lane fixed LN7 -> camss endpoint data-lanes=<0 1 2 3> is right.
  settle_cnt: 400M/200M -> 12, 800M/200M -> 11; timer clk picks link_freq/4*1.05
  from {100M,200M,269.33M}.
- CSID ops_4_7 (same as 8x96): CORE_CTRL_0 lane_cnt-1|lane_assign<<4, CORE_CTRL_1
  csiphy_id<<17|0x9, CID LUT + CID_n_CFG = ISPIF_EN|RDI_EN|decode|RAW_DUMP.
- ISPIF: ispif_res_660, line_num 4, formats_8x96; set_stream configures clk mux,
  validate status, select csid/vfe line, cid 0, irq, CMD_ENABLE_FRAME_BOUNDARY.
- VFE vfe_ops_4_8: reset interrupt works (otherwise vfe_get fails); RDI0 SOF is
  IRQ_STATUS_1 bit 29; reg_update also waits for frame boundary -> both timeouts
  mean no frame data reaches VFE RDI0.
- Note: test 1 had direct csid->vfe links enabled by default; test 2 (ISPIF) needed
  libcamera/cam to enable csid0->ispif0->vfe0_rdi0 links (not confirmed enabled).

## Hypotheses (ranked) and next-session plan (wait for main session go-ahead)
H1. 1080p mode/link-freq mismatch: test full-res 4032x3016 (explicit 1600Mbps,
    4-lane, 24MHz). If full-res works -> regenerate imx386.bin dropping 1080p or
    fixing its link_freq. (libcamera chose 1080p for 1280x720 request.)
H2. libcamera simple pipeline did not enable CSID->ISPIF->VFE links/formats after
    ISPIF appeared: verify with manual media-ctl + raw v4l2-ctl capture and dump
    media-ctl -p after setup.
H3. CSIPHY/CSID register-level mismatch for sdm660 (CSID 4.7 ops vs CSID 3.5 hw,
    top GDSC): inspect with dynamic debug + register print instrumentation.
H4. Sensor tables don't match Smartisan module (PLL/lane order): would need stock
    HAL/sensor init extraction; deferred.

### Stage 0 (push new module, no streaming)
  scp ~/osborn-work/camera-fix/qcom-camss.ko.zst ->
    /lib/modules/7.4.0-sdm660/kernel/drivers/media/platform/qcom/camss/
  depmod 7.4.0-sdm660; sync; reboot (clean reboot normally returns in ~22s; if
  ping-only after reboot -> stop and ask user hard reset).
  After SSH: check sha256 prefix e10729b3...; dmesg | grep -E 'imx386|camss';
  media-ctl -p | grep -E 'msm_ispif|ENABLED'.

### Stage 1 (one short attempt, full-res mode, libcamera cam)
  echo 'file drivers/media/platform/qcom/camss/* +p' > /sys/kernel/debug/dynamic_debug/control
  timeout 20 cam -c 1 --capture=3 --file=/tmp/cam-full-#.ppm \
      --stream role=viewfinder,width=4032,height=3016 > /tmp/cam3.log 2>&1
  dmesg | tail -60 ; ls -la /tmp/cam-full-*
  If works: scp PPM to Windows camera-fix dir and convert to PNG.

### Stage 2 (manual raw V4L2 capture, bypass libcamera; only if Stage 1 fails)
  media-ctl -d /dev/media0 -l '"imx386 3-001a":0 -> "msm_csiphy0":0 [1]'
  media-ctl -d /dev/media0 -l '"msm_csiphy0":1 -> "msm_csid0":0 [1]'
  media-ctl -d /dev/media0 -l '"msm_csid0":1 -> "msm_ispif0":0 [1]'
  media-ctl -d /dev/media0 -l '"msm_ispif0":1 -> "msm_vfe0_rdi0":0 [1]'
  F=SRGGB10_1X10/4032x3016
  for e in '"imx386 3-001a":0' '"msm_csiphy0":0' '"msm_csiphy0":1' '"msm_csid0":0' \
           '"msm_csid0":1' '"msm_ispif0":0' '"msm_ispif0":1' '"msm_vfe0_rdi0":0'; do
    media-ctl -d /dev/media0 --set-v4l2 "$e[fmt:$F]"; done
  media-ctl -d /dev/media0 -p | grep -E 'ENABLED|fmt:SRGGB'
  v4l2-ctl -d /dev/v4l-subdev13 -c exposure=2000,analogue_gain=0,digital_gain=256
  v4l2-ctl -d /dev/video2 --set-fmt-video=width=4032,height=3016,pixelformat=BG10
  timeout 12 v4l2-ctl -d /dev/video2 --stream-mmap --stream-count=3 --stream-to=/tmp/raw.bin
  dmesg | tail -80  (dynamic debug on; VFE isr prints status0/status1)

### Stage 3 (if still no SOF: instrumented module)
  Add dev_info dumps in qcom-camss (module-only):
  - csiphy_stream_on_legacy: link_freq, lane_mask, cfg lanes, timer_clk_rate
  - csid_configure_stream: CORE_CTRL_0/1, CID_n_CFG readback
  - ispif_set_stream: intf/csid/vfe and readbacks of INTF_INPUT_SEL/CMD
  - vfe_enable: RDI_CFG_x, IRQ_MASK_0/1 after start; VFE IRQ_STATUS_1 readback
  Build as qcom-camss-debug.ko.zst, push, reboot, one attempt.
  Also try direct CSID->VFE (disable ISPIF allocation) with full-res mode in case
  libcamera link-enable of ISPIF is the issue.

## Paths
- Windows: C:/Users/mei/AppData/Local/Temp/opencode/osborn/camera-fix/
- WSL persistent: ~/osborn-work/camera-fix/ (key ~/.ssh/osborn_key; WSL /tmp volatile)
- Kernel tree: ~/osborn-build/linux (make ... -j24 modules ~15s)
- Old working recovery: osborn/kx_recovery_signed9.img
- Current camera recovery: osborn/camera-fix/kx_recovery_cam.img (kernel #2 +
  osborn-camera.dtb + initramfs-persist); recovery partition mmcblk1p10.
