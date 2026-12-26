# Smartisan 坚果 Pro 2（osborn）mainline 驱动缺口与后续工作

> 对应草案：`sdm660-smartisan-osborn.dts`（基于 `sdm660-mainline/linux` 分支 `sdm660-7.4.0`）。
> 硬件依据见 `../hw/osborn_hardware.md`，原始日志在 `../hw/`。

## 0. 总览

| 子系统 | 硬件 | 主线现状（sdm660-mainline，7.4.0 分支） | 缺口等级 |
|---|---|---|---|
| 显示面板 | Tianma Synaptics TD4310 TDDI 1080×2160 | `panel-synaptics-td4310.c` 存在，但无 osborn 时序变体 | **中**（必须改驱动） |
| MDSS / DSI / GPU | SDM660 MDP5 + DSI0 + Adreno 512 | `sdm660.dtsi` 已支持（lavender/clover/athena 可用） | 低（仅集成/固件） |
| 触控 | Synaptics DSX/TD4310 TDDI @ I2C4 0x4b | `syna,rmi4-i2c` 通用驱动存在；athena-syna 用 0x70 | **中**（需真机验证，可能需 DSX 适配） |
| WiFi | WCN3990 (ICNSS/PCIe) | `qcom,wcn3990-wifi` / ath10k 存在（lavender/athena 已用） | **中**（需 osborn BDF/固件） |
| 蓝牙 / FM | WCN3990；stock 走 **SLIMbus btfmslim** | 主线仅 hci_qca UART（`qcom,wcn3990-bt`）；无 SLIMbus BTFM 驱动 | **高**（或验证 UART 路径） |
| 音频 | PM660L 模拟编解码 + LPASS + **MAX98927**（I2C2 0x3a） | 编解码驱动在主线；`qcom,sdm660-sndcard` 机器驱动未在 sound/soc/qcom 中找到；MAX98927 未接入路由 | **中高** |
| USB / Type-C | DWC3 + QUSB2 PHY；Type-C + PM660 USB-PD PHY | USB2 peripheral/high-speed 可用（lavender/athena 写法）；PD/角色切换未接线 | 中 |
| 充电 / 电池 | PM660 SMB2 + SMB1351（I2C2 0x1d）+ FG gen3 | PM660 charger/fg 驱动在主线（lavender/clover）；SMB1351 需核对驱动（clover 用过） | 低中 |
| 背光 / LCDB | PM660L WLED + LCDB（5.4 V） | WLED 驱动在主线；QPNP LCDB 稳压驱动缺失 → 草案用 `lcdb_fixed` 固定 5.4 V | 低 |
| 触感 | PM660 LRA 马达 | pmi8998-haptics 驱动在主线，支持 LRA | 低 |
| LED | PM660L LPG RGB 通知灯、flash LED v2（3 通道） | LPG 驱动在主线（需核对通道映射）；flash 驱动在主线（需映射） | 低 |
| 指纹 | FPC1020（reset GPIO20 / irq GPIO72 / pwr PM660L GPIO6） | 无主线驱动 | **高**（功能缺失） |
| 环境光 | NXU8010 RGBW @ I2C4 0x44 | 无主线驱动 | 中 |
| 传感器 | SSC（ADSP/SLPI QMI 传感器） | 主线无 SSC/QRTR sensor 支持 | **高**（功能缺失） |
| NFC | NQ-NCI 节点存在，但 dmesg `exit due to nfc not support` | 本机不支持；无需驱动 | 无 |
| 相机 | imx386、s5k4e8、s5k3p8sp + SDM660 ISP | 主线 CAMSS 对 SDM660/ISP 支持不足，无 sensor/EEPROM/actuator 驱动 | **高**（功能缺失） |
| 调制解调器 / 双卡 | MSS remoteproc（mba.mbn/modem.mbn） | `qcom,sdm660-mss-pas` 在主线（sdm630.dtsi） | 低中（固件/rmtfs） |

---

## 1. 显示（MDSS/DSI）与面板驱动

### 现状
- `sdm660.dtsi`/`sdm630.dtsi` 已包含 SDM660 的 MDSS/MDP5、DSI0/DSI1、DSI PHY（`qcom,dsi-phy-14nm-660`）、DSI OPP 表等；lavender/clover/athena 均在主线使用同一套。
- 面板驱动 `drivers/gpu/drm/panel/panel-synaptics-td4310.c`（2026-01 提交）已支持：
  - `syna,td4310` → 1080×1620，63×95 mm，`synaptics_td4310_init`（athena-syna）
  - `tianma,tl060fvms47-00` → 1080×2160，68×136 mm，`tianma_td4310_init`（HFP 108 / HSW 12 / HBP 60；VFP 6 / VSW 4 / VBP 33）
  - `shenchao,pt060jc-04n`、`txd,td4310-x00td`
- osborn 的 stock 面板为 `qcom,mdss_dsi_td4310_1080p_video`（panel-name `tianma td4310 1080p video mode fhd dsi panel`）：
  - 时序：HFP 44 / HBP 18 / HSW 2；VFP 8 / VBP 33 / VSW 2；60 fps；1080×2160；pixel clock ≈ 151.2 MHz；
  - reset 序列 `<1 2 0 2 1 3>` ms（downstream：reset 高 2 ms → 低 2 ms → 高 3 ms，之后发 on-command）；
  - on-command 含 `0x51 0xff`、`0x53 0x24`、`0x55 0x82`、`b0 04`、`d6 01`、`b6 33 5f 08 18 20`、`e4 01`、`e4 01 00 00 3e`、`b8/b9/ba`、`ce 55 40 56 6e 87 95 a0 b0 c4 cd d6 de e5 ec f3 ff 00 e3 04 04 42 04 69 5a`、`ca ...`、`f9 64`、`b0 03`，最后 `29 00`（sleep out 后等待 70 ms? 见 stock0.dts.txt 第 13640 行起完整序列）；
  - 4 lanes，video burst mode，RGB888，`MIPI_DSI_CLOCK_NON_CONTINUOUS`；
  - 物理尺寸 68×136 mm，背光 `pm660l_wled`，vddio 1.8 V（`pm660_l11`），vddneg/vddpos = LCDB 5.4 V。
- 实测：bootloader cont-splash 点亮（fb0 1080×2160-60，stride 4352），dmesg 显示 panel 正常 probe。

### 需要做的事
1. 在 `panel-synaptics-td4310.c` 新增 osborn 变体（建议 compatible `smartisan,osborn-td4310` 或 `tianma,tl060fvms47` 之外的新名，例如 `tianma,tl060fvms47-osborn`），填入 stock 时序（htotal 1144、vtotal 2203、pclk ≈ 151.2 MHz）与 `tianma_td4310_reset`（GPIO53 低有效）及完整 init 序列（`0x51/0x53/0x55/0xb0/0xd6/0xb6/0xe4/0xb8-0xba/0xce/0xca/0xf9` 等，`b0 03` 收尾）。
2. 更新 `dts` 中的 `compatible`（草案暂时用 `tianma,tl060fvms47-00` 占位，以便能绑定到现有驱动变体；**porch 不同，不能当作最终方案**）。
3. 在 `Documentation/devicetree/bindings/display/panel/` 补该 compatible 的 binding（若新增）。
4. 验证 DRM/MSM 显示路径（非 simplefb）需要 GPU zap 固件（`a512_zap.mbn`）与正确的 `zap_shader_region` 地址；stock 的 PIL 日志可用于确认地址（草案暂用 `0xfc400000 0x2000`，需验证）。
5. TE（GPIO59，`mdp_vsync`）与 panel reset（GPIO53）pinctrl 已按 lavender/athena 写入。

## 2. 触控（Synaptics DSX / RMI4）

### 现状
- 实测：`4-004b`，driver `synaptics_dsx_i2c`，固件 ID 2778326，输入 `synaptics_dsx`，IRQ GPIO67，x/y-flip；与面板共用 TD4310 复位（GPIO53）；无独立 reset 属性。
- 主线 `drivers/input/rmi4/rmi_i2c.c`（`syna,rmi4-i2c`）接受任意 I2C 地址，解析 `vdd`/`vio` 电源和中断；athena-syna 使用 `touchscreen@70`、jason 使用 `touchscreen@20`。
- 风险：虽然叫做 “RMI4”，Synaptics DSX downstream 驱动包含 TDDI 专用初始化/固件加载/0D 按钮/触摸唤醒等；stock 触控固件 ID 2778326 是否与主线 RMI4 F01/F11 通用协议兼容需实测。另外 `x-flip`/`y-flip` 在主线由 userspace（libinput 校准矩阵）处理。

### 需要做的事
1. 真机验证 `syna,rmi4-i2c` @ 0x4b + IRQ GPIO67 + reset-gpios GPIO53 能否枚举 F01（`rmi4-f01@1`）和 F11（`rmi4-f11@11`）；关注 `syna,startup-delay-ms`、`syna,reset-delay-ms` 以及 reset 与 panel 的时序冲突（两个驱动共用 GPIO53）。
2. 若 RMI4 不兼容：将 downstream `synaptics_dsx` TDDI 驱动（或 RMI4 TDDI 补丁）移植到主线；至少需要 `drivers/input/rmi4/` 的 TDDI 功能页（F01/F11/F1A?）或 `drivers/input/touchscreen/synaptics` 新驱动。
3. 方向（x/y flip）通过 libinput 校准或 DT 的 `touchscreen-swapped-x-y` / `touchscreen-inverted-x` 处理，需确认最终方向。

## 3. WiFi（ath10k / WCN3990）

### 现状
- 主线 `sdm630.dtsi` 已有 `wifi: wifi@18800000 { compatible = "qcom,wcn3990-wifi"; memory-region = <&wlan_msa_mem>; ... qcom,snoc-host-cap-8bit-quirk; qcom,no-msa-ready-indicator; }`，lavender/clover/athena 通过 `&wifi` 给 4 路供电并设置 `qcom,ath10k-calibration-variant`。
- osborn 实测：`icnss 18800000.qcom,icnss`，`WLAN FW is ready`，`wlan0` 可用；供电：l5a（0.848 V，live 525 mV 档）、l9a_pin_ctrl（1.8 V）、l6a_pin_ctrl（1.3 V）、l19a_pin_ctrl（3.3 V）；MSA 内存 0x85700000 1 MiB（+`guard` 0x85600000）已匹配主线默认。
- 缺口：
  1. **BDF / board-2.bin 校准数据**：需要 osborn 专用的 WLAN BDF（stock 的 `/vendor/firmware`、`/persist`、qcacld bdf 文件或 `qca-swiss-army-knife` 从 stock 二进制生成）；草案里 `qcom,ath10k-calibration-variant = "smartisan_osborn"` 是**占位名**，需替换为真实 board-id 字符串。
  2. **固件路径**：ath10k WCN3990 需要 `qcom/sdm660/osborn/firmware-5.bin`（或板级 `firmware-N.bin`）与 `board-2.bin`（由 qca-swiss-army-knife 生成/提取）；WLAN MAC 来自 stock 校准数据或 DT `local-mac-address`（stock 实测 `<WLAN_MAC>`）。
  3. **供电 pin-ctrl**：stock 用 `pm660_l9_pin_ctrl`/`l6_pin_ctrl`/`l19_pin_ctrl`（RPM pin control 电源），主线 lavender 写法是普通 `vreg_l9a_1p8`/`l6a_1p3`/`l19a_3p3`；若 ath10k 上电失败，需改用主线 RPM regulator 的 pin-ctrl 节点或确认 RPM 电压投票。
  4. IPA 数据面（`qcom,ipa`）在主线有驱动（`CONFIG_QCOM_IPA=m`），但 WiFi 数据不强制走 IPA 也可工作；若要 rmnet_ipa 加速，需要额外配置。

## 4. 蓝牙 / FM（WCN3990：SLIMbus vs UART）

### 现状
- osborn stock：BT/FM 通过 **SLIMbus**（`15240000.slim` + `qcom,btfmslim_slave`；`/sys/bus/slimbus/devices/btfmslim_slave`、`btfmslim_slave_ifd`、`sb-3`；`qcom.bluetooth.soc=cherokee`；CONFIG_BTFM_SLIM_WCN3990=y）；同时 stock DT 把 `uart@c1af000`（blsp2_uart1，`ttyHS0`）设为 okay。
- 主线：`qcom,wcn3990-bt`（`drivers/bluetooth/hci_qca.c`）是 **UART serdev** 驱动，lavender/athena 都用 `&blsp2_uart1` + `bluetooth { compatible = "qcom,wcn3990-bt"; vddxo/vddrf/vddch0/vddio; }`；主线没有 SLIMbus BTFM（`btfmslim`）驱动，也没有 WCN3990 FM 驱动。
- 供电：stock `bt_wcn3990`：core=l9a、pa=l6a、ldo=l19a、chip-pwd=`pm660l_bob_pin1`（dmesg 还提示缺 `qca,bt-vdd-io`/`qca,bt-vdd-xtal` 可选属性）。草案按 lavender 写 `vddio-supply = <&vreg_l13a_1p8>` 是**待验证假设**（chip-pwd 可能是 BOB pin1）。

### 需要做的事
1. 首选：真机验证 UART 路径（`blsp2_uart1` + `qcom,wcn3990-bt`，`max-speed 3200000`，`crnv21.bin`/`crnv21.tlv` 固件）：若能起来，蓝牙可用；需试不同 `vddio-supply`（l13a vs bob pin1）。
2. 若 UART 不可用（BT 只接到 SLIMbus）：移植/实现 WCN3990 SLIMbus BTFM 驱动（下游 `btfmslim_slave`，类似 `drivers/bluetooth/btfmslim*`），上游目前无对应框架；并补 SLIMbus controller 节点（`15240000.slim`）。
3. FM 收音机：下游走 WCN3990 BTFM SLIMbus（`qcom,wcn-btfm` 音频路由），主线无 FM 驱动 → 缺口。
4. 蓝牙 MAC：stock `<BT_MAC>`（来自 persist/bt 配置），主线由 BlueZ 读取固件地址或 `local-bd-address`。

## 5. 音频（PM660L 模拟编解码 + LPASS + MAX98927）

### 现状
- 声卡：stock `sdm660-snd-card-skush`（`qcom,sdm660-sndcard` in lavender/clover/athena DTS）；dmesg `msm_internal_init: default codec configured`。
- 编解码：PM660L `analog-codec@f000`（`qcom,pm8916-wcd-analog-codec`，主线 `sound/soc/codecs/msm8916-wcd-analog.c`）；LPASS 数字编解码（`qcom,msm8916-wcd-digital-codec`，`msm8916-wcd-digital.c`）；ADSP remoteproc + Q6AFE/Q6ASM/Q6ROUTING（`q6afe-dai.c`、`q6asm-dai.c`、`q6routing.c` 在主线）。
- **MAX98927** 扬声器功放：I2C2 0x3a，reset GPIO43，stock `maxim,max98927L`（`mono_stereo_mode`/`interleave_mode` 属性）；live probe 成功（ver 0x42，board_id 7）；WSA8810 全部禁用。主线有 `sound/soc/codecs/max98927.c`（compatible `maxim,max98927`，解析 `reset-gpios`、`interleave_mode`/`maxim,interleave-mode`、slot 配置）。
- **机器驱动缺口**：`qcom,sdm660-sndcard` 在 lavendar DTS 中被引用，但在检查的 `sound/soc/qcom/` 与 `sound/soc/qcom/qdsp6/` 目录里没看到 `sdm660*` 源码文件（上游主线也没有 `sdm660-sndcard`）；需要确认 sdm660-mainline 分支外的补丁集/驱动位置，或把 QRD 的 `sdm660-asoc-snd`（`sound/soc/msm/sdm660.c` downstream）移植为 ASoC machine driver。
- **USB-C 模拟音频**：stock 通过 PM660L MBHC 的 USB-C analog 模式（`qcom,msm-mbhc-usbc-audio-supported`、`usbc-analog-en1/2_gpio`）支持 USB-C 耳机/耳麦；主线 `msm8916-wcd-analog.c` 是否支持该 USB-C 模拟开关/GPIO 需要确认（很可能是 downstream 特性）。

### 需要做的事
1. 找到/实现 `qcom,sdm660-sndcard` machine driver（q6asm/q6afe + 模拟/数字 codec + 外置 amp）。
2. 为 MAX98927 增加 DAI link（CPU DAI 可能是 `PRI_MI2S_RX` 或 `LPI_MI2S_RX_X`，stock asoc-cpu 列表有 `msm-dai-q6-mi2s.0..3,7..12`；需从 stock dmesg/路由确认 MAX98927 接在哪一路 MI2S/I2S）和 DAPM 路由；在 DT 中补 `sound-dai = <&speaker_amp>` 节点。
3. 验证 ADSP remoteproc 固件（`qcom/sdm660/osborn/adsp.mbn`，以及 `adsp_region` 8 MiB 保留）。
4. USB-C 耳机检测/模拟开关：若主线 MBHC 不支持，需要补驱动或先仅保留 earpiece/speaker。

## 6. 电源、充电、电池、触感、LED

- **LCDB 稳压**：主线无 QPNP LCDB 驱动（`qcom,qpnp-lcdb-regulator`），草案用 `lcdb_fixed` 5.4 V（实测 ldo/ncp=5400 mV、bst=5500 mV，bootloader 已开）。后续可添加 LCDB 驱动以正确控电。
- **SMB1351 并联充电**：stock `qcom,smb1351-charger`（`qcom,parallel-charger`，float 4400 mV，recharge 100 mV，EN 极性 1）。mainline clover DTS 曾使用 `compatible = "qcom,smb1351"`（未在主树确认其驱动，可能在 `drivers/power/supply/qcom_smbb.c`/`qcom-smb1351` patch 中）；如无驱动，先只启 PM660 SMB2 充电，SMB1351 可后补。
- **电池/FG**：PM660 FG gen3（`qcom,pmi8998-fg`）在主线支持；`simple-battery` 参数：3469 mAh / 4.4025 V（实测 `charge_full_design`/`voltage_max_design`）；ATL profile（10 kΩ），SCUD profile 为 100 kΩ 备选。注意 stock 的 `smartisan_oscar_atl` 电池曲线（OCV/阻抗表）未导入，主线的 FG 驱动需要电池 OCV 表才能准确 SOC（可能需把 vendor 电池 profile 转成 mainline 的 `monitored-battery` 节点 + 电池数据）。
- **触感**：pmi8998-haptics 驱动在主线；LPASS 的 LRA 配置用 `HAP_TYPE_LRA`、`HAP_PLAY_DIRECT`、`HAP_WAVE_SINE`、`wave-play-rate-us = 4255`。可选属性 `qcom,vmax-mv`/`qcom,ilim-ma` 需要核对 binding 是否支持。
- **RGB LPG**：`leds-qcom-lpg` 在主线；PM660L 4 通道（triled 红/绿/蓝 = 通道 0/1/2 → 主线 reg 1/2/3，待验证）；stock LED 名 red/green/blue。草案中 `pm660l_lpg` 保持 disabled + 注释示例。
- **Flash**：`leds-qcom-flash`（`qcom,pm660l-flash-led`）在主线，sysfs 有 flash_0/1/2、torch_0/1/2、switch_0/1；需把 3 路通道/双色温及 switch 映射清楚（草案 disabled）。
- **FPGA/其他传感器**：无。

## 7. 指纹、ALS、传感器、NFC、相机

### 7.1 指纹（FPC1020）
- 实测 `ro.boot.fingerprint.id=fpc`，dmesg `fpc1020_probe: ok`，`uinput-fpc`。stock DT 引脚：reset TLMM GPIO20、IRQ TLMM GPIO72、pwr PM660L GPIO6、vdd_io = pm660_l13（1.8 V）；downstream 驱动 `fpc,fpc1020`（`fpc1020_platform`），`fpc,enable-on-boot`。
- **主线无 fpc1020 驱动**（内核无 `drivers/input/fingerprint`；fpc1020 常见于 Android downstream / postmarketOS 社区驱动）。移植 fpc1020 驱动（或使用 libfprint 支持的方案不适用该型号）是后续工作。

### 7.2 ALS（NXU8010）
- I2C4 0x44，driver `nxu8010`，"NXU8010 RGBW" 环境光/色温传感器，vdd=`pm660l_l3` 3.3 V，无中断（轮询）。
- **主线无驱动**；可写简单 IIO 驱动（读 RGBW/ALS 寄存器），或在 SSC 传感器框架可用后走 SSC。可参考 downstream `CONFIG_INPUT_NXU8010_RGBW`。

### 7.3 SSC 传感器
- 加速度计/陀螺仪/磁力计/接近等由 ADSP/SSC（`sensors.qcom` / QMI）提供，AP 侧无独立 I2C 设备节点。
- **主线无 Snapdragon Sensor Core (SSC) / QRTR sensors 支持**（尤其 SDM660 的 SLPI）。这是功能缺口；只能等/移植 SSC 驱动，或从 downstream 找实际 I2C 传感器型号后直接挂 Linux IIO 驱动（需要硬件资料，DT 中目前没有这些节点）。
- `qcom,msm-ssc-sensors` 在 stock DT 中（`soc/qcom,msm-ssc-sensors`）。

### 7.4 NFC
- stock DT 有 `nq@28`（`qcom,nq-nci`，I2C6），但 dmesg：`nq-nci 6-0028: nqx_probe: exit due to nfc not support`。本机不支持/未配置 NFC → 草案不使能、不列为驱动缺口。

### 7.5 相机
- 3 路 sensor：`imx386`（主摄，带 `imx386_fm24c64d` EEPROM）、`s5k4e8`、`s5k3p8sp`；downstream 用 MSM 相机栈（`msm_csiphy/csid/ispif/vfe/cpp/jpeg`），`/dev/media0..2`。
- 主线 `drivers/media/platform/qcom/camss` 对 SDM660 的 CSID/ISP/VFE 支持有限/未完成（defconfig 里 `CONFIG_VIDEO_QCOM_CAMSS=m`，但 sdm660 相机栈基本是 downstream 专属）；无 `imx386`/`s5k4e8`/`s5k3p8sp` sensor 驱动、无 EEPROM/actuator 支持。相机是**高优先级缺口**之一。

## 8. USB / Type-C / 其他

- USB：DWC3 + QUSB2 PHY，high-speed peripheral 在主线可用（athena/lavender 同款写法）；stock 用 PM660 `qcom,usb-pdphy@1700` 作 extcon 做 Type-C 角色检测（启动时 `usbpd_create failed: -517` deferred 但充电/ADB 工作）。
- 主线 defconfig 有 `CONFIG_TYPEC_QCOM_PMIC=m`（可能对应 drivers/usb/typec 的 qcom PMIC Type-C/PD 驱动）；本草案未接入 Type-C PD/角色切换，仅写 peripheral。TODO：查证 mainline 的 qcom PMIC Type-C/PD 驱动是否支持 PM660（stock：`qcom,usb-pdphy@1700` / `qcom,pm660-pdphy`）并补 node/extcon。
- 串口调试：`blsp1_uart2`（0xc170000，`ttyMSM0`）在 stock 里是 console/earlycon，草案放 `stdout-path = "serial0:115200n8"` 并启用 `&blsp1_uart2`（与 lavender/athena 写法一致）。在 SDM660 上需确认 debug UART 引脚/板级连接（stock pinctrl 有 `uart_console_active`）。
- 预留内存/rmtfs：stock dmesg 的保留区列表**没有 rmtfs_mem**（stock 用 downstream 自己的 rmtfs 共享内存机制）；主线的 `rmtfs_mem`（默认 0x85e00000 2 MiB）需验证不会与 stock 布局冲突（stock 在 0x85e00000 附近未见保留区；0x86000000 起是 smem/tz）。modem 起来需要 userspace `rmtfs` 和正确 client-id。
- 固件路径：草案用 `qcom/sdm660/osborn/{mba,modem,adsp,venus,a512_zap,crnv21}.mbn|bin`，需要从 stock `modem/dsp/venus` 分区与 `/vendor/firmware` 提取并重命名（athena 用 `qcom/sdm660/athena/` 目录）。
- **DT 绑定与构建集成**：
  - 在 `Documentation/devicetree/bindings/arm/qcom.yaml` 的 SDM660 段加入 `"smartisan,osborn"`（以及对应的 `smartisan` vendor 前缀在 `vendor-prefixes.yaml` 是否已存在需确认，若无需添加 `smartisan:`）。
  - 在 `arch/arm64/boot/dts/qcom/Makefile` 增加 `dtb-$(CONFIG_ARCH_QCOM) += sdm660-smartisan-osborn.dtb`（按字母顺序放在 sdm660-bbry-* 之后 / sdm660-vsmart-* 之前或按仓库排序习惯）。
  - 构建：sdm660-mainline/infra 提供 `alpine-kbuilder`（Alpine 3.24 + clang/lld/dtc/pmbootstrap/mkbootimg）和 `docker-github-runner`（Ubuntu 26.04 + clang-22）；内核 defconfig 为 `arch/arm64/configs/sdm660_defconfig`；启动链参考 org 仓库 `lk2nd`（custom bootloader）、`u-boot`（main-sdm660）、`qca-swiss-army-knife`（WLAN BDF/固件）、`alsa-ucm-conf`（UCM）。
  - **本草案已用 dtc 1.7.2 + 主线 sdm660/p/gpio 头文件做过独立编译验证**（`cpp -P` 预处理后 `dtc -I dts -O dtb`），产出 `sdm660-smartisan-osborn.dtb`（59 KB），仅有一条 sdm630.dtsi 自带的 `i2c@c1b7000`/`spi@c1b7000` unit-address 重复 warning（见 `dtc-compile.log`）；未进入完整内核树做 `make dtbs`/dt-schema 检查。

## 9. 优先级建议

1. **P0**：让 mainline 能启动到 simplefb/串口：合并草案 DTS，验证 reserved-memory（尤其 `qhee_code` 大小、rmtfs、zap 区）、UART console、eMMC、PMIC 稳压（RPM regulators）。
2. **P0**：显示面板 TD4310 osborn 变体（`panel-synaptics-td4310.c` 新增 variant）+ DRM/MSM 点亮；触控 RMI4 验证。
3. **P1**：WiFi（BDF/固件 + ath10k）和蓝牙（先试 UART hci_qca，再决定是否移植 btfmslim SLIMbus）。
4. **P1**：音频机器驱动 + MAX98927 路由 + ADSP 固件。
5. **P2**：SMB1351、LCDB regulator、LPG RGB、flash LED 映射、Type-C PD/extcon。
6. **P3**：FPC1020 指纹、NXU8010 ALS、SSC 传感器、相机（工作量大，多在主线无基础设施）。
