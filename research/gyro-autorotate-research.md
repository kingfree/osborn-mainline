# 坚果 Pro 2（osborn / OS105）主线 Linux：陀螺仪/加速度计自动旋转可行方案调研

- **日期**：2026-12-26（手机只读检查时间约 22:20–22:45；SSH 曾中断一次，重连后数据一致）
- **目标环境**：Smartisan Nut Pro 2（osborn，SDM660，4 GB）· 内核 `7.4.0-sdm660`（`sdm660-mainline/linux` 分支 `sdm660-7.4.0`，HEAD `8bd4d00fcc28`）· Arch Linux ARM aarch64 · Hyprland 0.57.2 + Omarchy 4.5.0 · 已有 `/usr/local/bin/osborn-rotate`（改 `~/.config/hypr/monitors.lua` 的 `transform` 并 `hyprctl reload`）
- **方法**：只读 SSH 查手机（`/sys`、`/proc/config.gz`、`lsmod`、`dmesg`、`debugfs` 读原厂分区）+ 本机 WSL 里已有的内核源码树 `~/osborn-build/linux`（与上游 `sdm660-7.4.0` 对应文件逐字节校验一致）+ 联网核对上游仓库/PR/打包。**未在手机上写入、安装、卸载、重启或点屏**。
- **配套文件**：同目录 `osborn-autorotate` 即本文 §3.4 的守护进程源码（可直接拷到手机 `/usr/local/bin/`）。

---

## 0. 结论（TL;DR）

1. **sdm660 的传感器核心（SSC）跑在 ADSP 上，不是 SLPI，也不是 CDSP。** 手机的 ADSP 已经正常启动（`adsp.mbn`，含全套 Qualcomm SSC 传感器驱动），内置音频也依赖它；`cdsp` 的 `-22 initializing firmware cdsp.mdt` 与传感器无关，不必修。
2. **主线内核已经带齐所需驱动，手机上也已编好模块**：`qcom_sns_reg`（内核态 Sensors Registry QMI 服务）+ `qcom_smgr` / `sns_smgr`（QRTR/QMI Sensor Manager 核心）+ `qcom_smgr_accel/gyro/mag/prox/pressure`（标准 IIO 设备）。`qcom_sns_reg` 开机已自动探测，**唯一失败原因就是缺固件 `qcom/sensors/sns.reg*`**（`dmesg` 里的 `-ENOENT`）。
3. **关键发现：本机原厂 `persist` 分区（`/dev/mmcblk1p35`）里就放着这份注册表 `/sensors/sns.reg`**：25468 字节（`0x637C`，正好覆盖 `qcom_sns_reg.c` 的 `group_map` 最大偏移 `0x6100+0x1c`），`sha256=5d3b0da3f504f27f74a4dddb8c886a0205a518f9499dcddb2e6ac55dd2cf1c3a`。用 `debugfs` 只读提取即可，不需要刷机/挂载/动 Android。它就是缺的那块拼图。
4. **不需要 libssc / ssccli / hexagonrpcd / fastrpc**：那是 SDM845+（SLPI + fastrpc + protobuf）的路线；sdm660 是 QMI "Sensor Manager" 路线，`qcom_smgr` 直接经 QRTR 和 ADSP 说 QMI，并且用内核自带 `qcom_sns_reg` 供注册表。postmarketOS 的 `libssc` 与 `ssccli` 在本机用不上。
5. **硬件型号**：AP 侧 I²C 上没有任何加速度计/陀螺仪/磁力计（只有触控 RMI4、光线 NXU8010、功放 MAX98927、NFC）。传感器挂在 SSC 的 I²C 上，由 ADSP 探测。解码 persist `sns.reg` 可见候选实例：**InvenSense ICM206xx（`[INVN ACCEL]`）或 Bosch BMI160（加速度计+陀螺仪），都在 SSC I²C bus 3 地址 0x68**；另有 MEMSIC 磁力计（0x30）、Sensortek STK3X1X 光感/距感（0x48）、ROHM BU52053NVX 霍尔。实际焊的是哪一颗由 ADSP 启动时探测芯片 ID 决定，**主线一旦跑通，`dmesg | grep smgr` 会直接打印真实厂商与型号**。两颗候选都是 6 轴，所以“有加速度计”基本确定；自动旋转本来就只需要加速度计，不需要陀螺仪。
6. **用户态推荐路线**：`iio-sensor-proxy`（ALARM 官方源有 `3.9-1`，依赖 `libssc 0.4.4-1` 也在源里）负责 Claim/释放 IIO 缓冲、应用驱动给的 `mount matrix`、做 35° 阈值+回滞判定并在系统总线 `net.hadess.SensorProxy` 上发布 `AccelerometerOrientation`；再写一个 ~260 行 Python 守护进程（`python-gobject` 手机已装）订阅该属性，**稳定 1.5 s 才动作**，按已知映射 `normal→0, left-up→1, bottom-up→2, right-up→3`（与 OmaMobile `autorotate.py`、`iio-hyprland` 相同）调用现有 `osborn-rotate normal|right|inverted|left`，并处理：手动旋转让位（检测到 transform 被别人改了 → 暂停自动旋转直到设备转到其它方向）、`/run/osborn-autorotate.lock` 锁定开关、锁定期间 `ReleaseAccelerometer`、采样率上限 20 Hz（驱动默认用传感器最高 ODR，会耗电）。
7. **备选路线**：若 `iio-sensor-proxy` 与 `qcom_smgr` 配合有坑，可直接读 `/dev/iio:deviceX` 的 kfifo 缓冲（自己写 `scan_elements/*_en=1`、`buffer/enable=1`、解析 3×s32+timestamp）并用同一守护逻辑；**不能直接轮询 sysfs `in_accel_x_raw`**，因为 `qcom_smgr` 的 IIO 驱动只支持缓冲模式，没有 `IIO_CHAN_INFO_RAW` 直接读。若 ADSP 里根本不出传感器（说明原厂注册表与 osborn BOM 不匹配），AP 侧无计可施（传感器不在 AP 总线上），只能反查/寻找 osborn 专用注册表，成功率骤降。
8. **预计工作量**：0.5–1 天（固件+验证 1–2 h，软件栈+守护进程+校准 2–4 h）。**成功率约 80–85%**：依赖项全部就位、上游在 lavender、whyred、clover-plus、asus-x00td、sony-pioneer 等多台 sdm660/sdm630 上验证过；不确定性集中在 (a) osborn 的通用注册表是否能让 ADSP 枚举出传感器、(b) 方向映射/挂载矩阵需实测校准、(c) `iio-sensor-proxy` 与 `qcom_smgr` 缓冲的细节。风险主要是 ADSP 侧（共享音频），不是变砖。

---

## 1. 现状与硬件识别

### 1.1 手机只读实测快照（2026-12-26）

| 项目 | 实测值 |
| --- | --- |
| 内核 | `7.4.0-sdm660`；`/proc/config.gz`：`CONFIG_IIO_QCOM_SMGR=m`、`CONFIG_IIO_QCOM_SMGR_ACCEL/GYRO/MAG/PROX/PRESSURE=m`、`CONFIG_QCOM_SNS_REG=m`、`CONFIG_QRTR=m`、`CONFIG_QRTR_SMD=m`、`CONFIG_QCOM_QMI_HELPERS=m`、`CONFIG_QCOM_PAS=y`、`CONFIG_QCOM_Q6V5_PAS=m`、`CONFIG_QCOM_SSC_BLOCK_BUS=y` |
| remoteproc | `remoteproc0` = `4080000.remoteproc` **running**（WCN3990 `mba.mbn`）；`remoteproc1` = `adsp` **running**（`qcom/sdm660/osborn/adsp.mbn`，11,637,196 B，sha256 `694797c935a11ebb1acfe770db009648e6fef77367057703886e910e229e13e5`）；`remoteproc2` = `cdsp` **offline**（`fw=cdsp.mdt`，开机 `-22`，与传感器无关） |
| 已加载模块 | `qrtr`、`qrtr_smd`、`qmi_helpers`、`qcom_common`、`qmi_tmd`、`qcom_sns_reg`（`lsmod` 中 refcount 0）；**`qcom_smgr` 未加载** |
| 已编好的传感器模块 | `/usr/lib/modules/7.4.0-sdm660/kernel/drivers/soc/qcom/qcom_sns_reg.ko.zst`；`…/drivers/iio/common/qcom_smgr/qcom_smgr.ko.zst`；`…/qmi/sns_smgr.ko.zst`；`…/drivers/iio/accel/qcom_smgr_accel.ko.zst`；`gyro/qcom_smgr_gyro.ko.zst`；`magnetometer/qcom_smgr_mag.ko.zst`；`proximity/qcom_smgr_prox.ko.zst`；`pressure/qcom_smgr_pressure.ko.zst`（`modules.dep` 依赖完整） |
| `qcom_sns_reg` 开机日志 | `Direct firmware load for qcom/sensors/sns.reg-smartisan,osborn failed with error -2` → `… sns.reg failed` → `Failed to load fw from: qcom/sensors/sns.reg*` → `error -ENOENT: qcom_sns_reg probe failed!` |
| 固件目录 | `/lib/firmware/qcom/sensors/` **不存在** |
| IIO 设备 | 仅 `iio:device0` = `pm660-rradc`、`iio:device1` = `800f000.spmi:pmic@0:adc@3100`（无加速度计） |
| 已装相关包 | `e2fsprogs 1.47.4-1`（有 `debugfs`）、`python-gobject 3.58.2-1`、`python-dbus 1.5.1-1`、`hyprland 0.57.2-5`、`omarchy 4.5.0-3`；**未装** `iio-sensor-proxy`、`iio-utils`、`libssc`；ALARM 源里三者分别有 `3.9-1`、`7.4-1`、`0.4.4-1` |
| `/etc/modules-load.d/osborn.conf` | 仅 `gpio-shared-proxy`、`panel-synaptics-td4310`、`rmi_i2c`、`ath10k_snoc`、`msm`（无传感器模块） |
| Hyprland 当前方向 | `/home/osborn/.config/hypr/monitors.lua` 第 8 行 `hl.monitor({ output = "", …, transform = 1 })`（当前横屏） |
| 原厂 `persist`（p35） | `/sensors/sns.reg` **存在**：25468 B，mtime 2026-12-26 06:10，sha256 `5d3b0da3…cf1c3a`；`/sensors/aon_enable`、`/sensors/sensors_settings` 也在 |
| 原厂 `system`（p43） | `/etc/sensors/hals.conf`（内容 `sensors.ssc.so`）、`/etc/sensors/sensor_def_qcomdev.conf`（216008 B，含 `:hardware sdm660` 段）；`/vendor/etc/flp.conf`、`/vendor/firmware/{libpn553_fw.so,msadp}`；`/vendor/lib64/hw/{sensors.ssc.so,libsensor_reg.so,mmi_sensor.so,sensor_calibrate.so,libsensor1.so}` |
| 其他分区 | p17 `dsp` ext4 = ADSP 动态模块 `/adsp`（`fastrpc_shell_0`、`AlacDecoderModule.so.1` 等，非注册表）；p44 `cache`；p47 `klogdump`（空）；无独立 vendor 分区；p16 `modem`（vfat `/image`）是 `adsp.mbn` 等来源 |

### 1.2 传感器挂在哪：ADSP/SSC，不在 AP 的 I²C 上

- 原厂内核源码（[anrui2032/android_kernel_smartisan_sdm660，branch `lineage-18.1`](https://github.com/anrui2032/android_kernel_smartisan_sdm660/tree/lineage-18.1)）：
  - [`arch/arm/boot/dts/qcom/osborn-sdm660-qrd.dts`](https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/osborn-sdm660-qrd.dts) 只 include `sdm660.dtsi`、`sdm660-qrd.dtsi`、`oscar-audio/camera/haptics/key.dtsi`、`osborn-leds.dtsi`，**没有任何传感器节点**。
  - [`sdm660-qrd.dtsi` 第 143–146 行](https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/sdm660-qrd.dtsi#L143-L146)：
    ```dts
    &soc {
        qcom,msm-ssc-sensors {
            compatible = "qcom,msm-ssc-sensors";
        };
    };
    ```
    绑定文档 [`Documentation/devicetree/bindings/qdsp/msm-ssc-sensors.txt`](https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/Documentation/devicetree/bindings/qdsp/msm-ssc-sensors.txt) 写明：`qcom,firmware-name` 是可选属性，"Firmware name is not required, if sensors driver is sharing processor for execution"——即 **sdm660 下传感器驱动与 AP 共享 ADSP（不单独加载 SLPI 固件）**。
  - [`arch/arm64/configs/osborn_defconfig`](https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm64/configs/osborn_defconfig)：`CONFIG_SENSORS_SSC=y`、`CONFIG_MSM_ADSP_LOADER=y`、`CONFIG_MSM_CDSP_LOADER=y`、`CONFIG_MSM_ADSPRPC=y`。
- 主线 osborn DTS（`files/dts/sdm660-smartisan-osborn.dts`）里 AP 侧 I²C 全部设备：I²C4 `0x4b` 触控（`syna,rmi4-i2c`）、I²C4 `0x44` 光线 **NXU8010**（注释：无主线驱动，未启用）、I²C2 `0x3a` 扬声器 MAX98927、I²C6 `0x28` NFC NQ-NCI。**没有加速度计/陀螺仪/磁力计/接近传感器。**
- 原厂 `adsp.mbn` 的 `strings` 直接包含 Qualcomm SSC 传感器驱动框架与各家驱动：`BOSCH BMI160 Driver` / `BMA2X2`、`InvenSense ICM206XX Driver`（ICM20600/20602/20607/20608/20609/20621/20622/20689/20690）、`AK09911…AK09918`、`MMC3xxx`、`MPU6xxx`、`STK342X`、`LTR55X`、`APDS-99xx`、`sns_dd_alsprx_stk342x.c` 等。也就是说**传感器驱动的“固件侧”已经在现有 adsp.mbn 里**，主线不需要另找 SLPI/传感器专用固件。
- 结论：**AP 不可能用普通 I²C/SPI IIO 驱动直接读传感器**（不在 AP 总线上、没有 AP 侧 DTS/GPIO/电源描述）。唯一 AP 侧光感 NXU8010 也与旋转无关，且无主线驱动。

### 1.3 原厂注册表：`persist` 里的 `/sensors/sns.reg`

- 原厂 Android 的传感器 HAL 是 `/vendor/lib64/hw/sensors.ssc.so`（`/etc/sensors/hals.conf` 指向），它和 ADSP 的 SSC 通过 QMI 通信；启动时由 ADSP 向 AP 的 Sensors Registry 服务按 group 索取注册表数据，二进制合并文件持久化在 `/persist/sensors/sns.reg`（QTI 传感器注册表格式；[msm8996-mainline/sns-reg](https://gitlab.com/msm8996-mainline/sns-reg) 是它的用户态参考实现，`qcom_sns_reg.c` 注释写明 "Based on sns-reg userspace daemon code by Yassine Oudjana" 并把 `group id → sns.reg 偏移/长度` 的 `group_map` 搬进了内核）。
- 我们只读提取验证（**未挂载分区**，直接 `debugfs` 读块设备）：
  - 大小 **25468** 字节（`0x637C`）；`qcom_sns_reg.c` 的 `group_map` 最大用到偏移 `0x6100 + 0x1c = 0x611c`，尺寸吻合。
  - 文件头与若干 group 非零（见 1.4 解码），`strings` 只露出 `ger.sns`、`qcomdev`（不是文本格式）。
  - mtime 是 2026-12-26 06:10（本机原厂 Android 最近一次运行时由 `sensors.ssc.so` 依据 `/etc/sensors/sensor_def_qcomdev.conf` 生成/刷新；`sensor_def_qcomdev.conf` 是通用 qcomdev 默认值，含 `:hardware sdm660` 段）。因此它是**该机 stock ROM 实际使用的注册表**。
- 上游旁证：`sdm660-mainline/linux` PR #172（minlexx）：*"hard to test with our setup where msm-firmware-loader **always** finds `sns.reg` from persist partition"*——postmarketOS 的 sdm660 设备靠 `msm-firmware-loader` 从 persist 分区取 `sns.reg`；我们用 `debugfs` 做同样的事。

### 1.4 osborn 传感器候选（解码 persist `sns.reg`）

用 `qcom_sns_reg.c` 的 `group_map` 做偏移、[msm8996-mainline/sns-reg `map.c`](https://gitlab.com/msm8996-mainline/sns-reg/-/blob/master/map.c) 的 group/key 定义拆值，再把 UUID 对照原厂 `/etc/sensors/sensor_def_qcomdev.conf` 的 `:hardware sdm660` 段（`SSI SMGR Cfg N` 块），得到：

| sns.reg 组 (偏移) | UUID / conf 块 | 器件（ADSP 内驱动） | I²C 总线/地址（SSC 侧） | 备注 |
| --- | --- | --- | --- | --- |
| 2690 (`0x1700`) | `2c95aafbde68bd9d` / `c04992988b1365d3` | **InvenSense `[INVN ACCEL]`**（ICM206xx 驱动），6 轴 | bus 3，`0x68`，gpio1=68（DRI） | 与 BMI160 同地址，二选一 |
| 2692 (`0x1800`) | `0f4d0fd654c7eab5` / `d646cb83ec0cd5a5` | **Bosch BMI160 Accel**（DRI/FIFO） | bus 3，`0x68` | `reg_group_id=1000` |
| 2693 (`0x1900`) | 同 2692 | **Bosch BMI160 Gyro** | bus 3，`0x68` | `reg_group_id=1010`，6 轴 |
| 2694 (`0x1a00`) | `0b25b8431bfd46bc` / `c14075963795c661` | MEMSIC 磁力计（POLL） | bus 3，`0x30` | 仅参考 |
| 2695 (`0x1b00`) | `8b11a21aa55e6586` / `a4524f726702e351` | Sensortek STK3X1X ALS+Prox | bus 3，`0x48`，gpio1=70 | 仅参考（非 NXU8010） |
| 3020 (`0x3500`) | `7e412494d22ec81e` / `5da5cb55d3c7bd84` | ROHM BU52053NVX 霍尔 | GPIO 13（地址字段 dummy） | 仅参考 |

- 注册表里同时存在 **INVN ACCEL** 与 **BMI160 accel+gyro** 两套候选，说明它是 QTI 参考配置，**实际 BOM 由 ADSP 启动时在 SSC I²C 上探测芯片 ID 决定**（ADSP 回给 AP 的 `ALL_SENSOR_INFO` 只列探测成功的）。
- 主线传感器服务跑起来后，内核日志会给出真实型号，格式见上游 PR #82/#117 在其它 sdm660 机上的实测输出：
  - lavender：`0x00,0: BOSCH BMI120 Accelerometer` / `0x0a,0: … Gyroscope` / `0x14,0: AKM AK09918 Magnetometer` / `0x28,0: Sensortek stk3x3x alsprx`
  - whyred：`0x00,0: InvenSense ICM20607 Accelerometer` / `0x0a,0: InvenSense ICM20607 Gyroscope` / `0x14,0: AKM AK09918 Magnetometer` / `0x28,0: LiteOn LTR578 ALSPS`
  - asus-x00td：`0x00,0: BOSCH BMI160 Accelerometer` / `0x0a,0: BOSCH BMI160 Gyroscope` / `0x14,0: AKM AK09918 Magnetometer`
- 所以：**最终型号 = `dmesg | grep -iE 'qcom_smgr|smgr'` 打印的 `vendor name`**。可能是 `InvenSense ICM206xx` 或 `BOSCH BMI160`（两者都是 6 轴：三轴加速度+三轴陀螺）。如果只出现加速度计没有陀螺仪也不影响自动旋转。
- 说明：这份注册表是 stock Android 在 2026-12-26 06:10 生成的；若想对比原厂出厂值，可查项目当初 EDL 备份里的 p35 镜像（本仓库未包含）。

### 1.5 陀螺仪与自动旋转

- 自动旋转只需判断重力方向：**加速度计足够**；`iio-sensor-proxy` 的 `AccelerometerOrientation` 纯由三轴加速度计算，不用陀螺仪。陀螺仪只对游戏/平滑/姿态融合有意义。
- `qcom_smgr_gyro` 模块已编好（`qcom-smgr-gyro` IIO 设备）；若 ADSP 枚举到 `0x0a`，`modprobe qcom_smgr_gyro` 即可作为 IIO 陀螺使用（将来游戏/指南针可再用）。

---

## 2. 主线 Linux SDM660 传感器栈

### 2.1 架构总览

```
┌───────────────────────────── 用户态 ─────────────────────────────┐
│ osborn-autorotate (root systemd service, Python)                 │
│   └─ D-Bus system bus: net.hadess.SensorProxy (AccelerometerOrientation)
│        └─ iio-sensor-proxy 3.9 (systemd: iio-sensor-proxy.service) │
│             └─ 读 /dev/iio:deviceX (kfifo buffer) + in_accel_mount_matrix
├───────────────────────────── 内核态 ─────────────────────────────┤
│ qcom_smgr_accel.ko  → IIO "qcom-smgr-accel" (kfifo buffer, 无直接 raw) │
│ qcom_smgr.ko        → QRTR 驱动，匹配 SNS_SMGR 服务 (0x0100 v1 inst 50) │
│ sns_smgr.ko         → QMI 消息编解码 (ALL_SENSOR_INFO/SINGLE_SENSOR_INFO/BUFFERING)
│ qrtr.ko + qrtr_smd.ko → AF_QIPCRTR (GLINK/SMD)                   │
│ qcom_sns_reg.ko     → Auxiliary driver "qcom_common.sns-reg"      │
│                       QMI server SNS_REG (0x010f v2 inst 0)，按 group 回 sns.reg 字节 │
│ qcom_common.ko / qcom_q6v5_pas.ko → ADSP remoteproc 唤醒时创建 auxiliary dev │
├───────────────────────────── 固件/硬件 ───────────────────────────┤
│ /lib/firmware/qcom/sdm660/osborn/adsp.mbn  (LPass ADSP，内含 SSC SMGR/Registry 客户端与传感器驱动)
│ /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn (或 sns.reg)  ← 本机 persist 提取
│ ADSP 的 SSC I²C bus 3：加速度计 @0x68（InvenSense 或 BMI160）、磁力计 @0x30、ALSPS @0x48
└──────────────────────────────────────────────────────────────────┘
```

### 2.2 为什么是 ADSP，不是 SLPI / CDSP

- `drivers/soc/qcom/qcom_sns_reg.c`（`sdm660-mainline/linux` 分支 `sdm660-7.4.0`）：
  - 第 252 行：`{ .compatible = "qcom,sdm660", .data = &sns_reg_target_adsp },`
  - `RPROC_ADSP` 对应 SSR 名称 `"lpass"`；`RPROC_SLPI` 对应 `"dsps"`（msm8996/8998 等才是 SLPI）。
  - QMI 服务：`SNS_REG_QMI_SVC_ID 0x010f`、`SNS_REG_QMI_SVC_V1 2`、`SNS_REG_QMI_INS_ID 0`；消息 `SNS_REG_GROUP_MSG_ID 0x4`。
  - 固件名：先试 `qcom/sensors/sns.reg-<根节点 compatible>`（osborn 是 `smartisan,osborn`，即 `sns.reg-smartisan,osborn`），再回退 `qcom/sensors/sns.reg`。
  - 由 `drivers/remoteproc/qcom_common.c` 的 `qcom_add_sns_reg_subdev()` 在 ADSP remoteproc prepare 时创建 auxiliary device `"sns-reg"`，`qcom_q6v5_pas.c` 在 `rproc_add()` 前调用 → **不需要在 DTS 里加任何节点**；ADSP `QCOM_SSR_AFTER_POWERUP`（`lpass`）后自动 `qmi_add_server`。
  - 注意 `qcom_sns_reg` 在 sdm660 上映射到 **ADSP**，所以只要 `&adsp_pil` 启用（现有 osborn DTS 已设 `firmware-name = "qcom/sdm660/osborn/adsp.mbn"`，音频已依赖它运行），传感器通道就已打通一半。
- `cdsp` 是计算 DSP（`1a300000.remoteproc`），sdm660 的传感器与它无关；`cdsp.mdt` 的 `-22` 可以完全忽略。也没有单独的 `slpi.mdt` 需要加载（`/lib/firmware/qcom/sdm660/osborn/` 里没有 slpi 文件，也不需要）。
- 手机内核源码与上游逐字节验证一致（2026-12-26 校验）：`drivers/soc/qcom/qcom_sns_reg.c`、`drivers/iio/common/qcom_smgr/qcom_smgr.c`、`drivers/iio/accel/qcom_smgr_accel.c`、`drivers/iio/gyro/qcom_smgr_gyro.c` 与 `https://raw.githubusercontent.com/sdm660-mainline/linux/sdm660-7.4.0/…` 相同。

### 2.3 关键内核代码与配置

上游文件（branch `sdm660-7.4.0`）：

| 文件 | 作用 / 关键点 | 上游提交（`sdm660-7.4.0`） |
| --- | --- | --- |
| [`drivers/soc/qcom/qcom_sns_reg.c`](https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/soc/qcom/qcom_sns_reg.c) | 内核态 Sensors Registry QMI server；`group_map[]`（~97 项，group id → sns.reg offset/size）；读取 `qcom/sensors/sns.reg*`，在 ADSP/SLPI AFTER_POWERUP 后启动 QMI 服务 | `02635d374390` (2025-03-06) "soc: qcom: Add in-kernel sensors registry implementation."（PR #57） |
| [`drivers/iio/common/qcom_smgr/qcom_smgr.c`](https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/iio/common/qcom_smgr/qcom_smgr.c) | QRTR 驱动匹配 `service=0x0100, instance=QRTR_INSTANCE(1,50)`；枚举传感器（ALL_SENSOR_INFO、SINGLE_SENSOR_INFO），为每颗注册 `qcom-smgr-accel/gyro/mag/prox-light/pressure/hall-effect` platform device；缓冲请求 `SNS_SMGR_BUFFERING_MSG_ID 0x21`，按最大原生 ODR 请求；硬编码 mount matrix `0,-1,0; -1,0,0; 0,0,1` | `542a9e7d6872` (2025-05-01) DEBUG 打印传感器（PR #82；源头为 Yassine Oudjana 的 "Fresh qcom_smgr" patchset） |
| [`drivers/iio/common/qcom_smgr/qmi/sns_smgr.h`](https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/iio/common/qcom_smgr/qmi/sns_smgr.h) / `sns_smgr.c` | QMI 结构定义（`SNS_SMGR_QMI_SVC_ID 0x0100`、`V1 1`、`INS_ID 50`；消息 0x05/0x06/0x21/0x22） | `d3ac8a7e4d87` 等 |
| [`drivers/iio/accel/qcom_smgr_accel.c`](https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/iio/accel/qcom_smgr_accel.c)（以及 `gyro/`、`magnetometer/`、`proximity/`、`pressure/` 同名驱动） | 注册 IIO 设备名 `qcom-smgr-accel`，3×s32 扫描通道 + timestamp，kfifo buffer；`read_raw` 只支持 SAMP_FREQ/SCALE，**不支持 IIO_CHAN_INFO_RAW** → 必须走 buffer | 同上 |
| [`drivers/remoteproc/qcom_common.c`](https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/remoteproc/qcom_common.c) / `qcom_q6v5_pas.c` | `qcom_add_sns_reg_subdev()` 创建 auxiliary device `"sns-reg"` | `4617caf82a33` (2025-03-07) |

`qcom_smgr.c` 的 mount matrix（第 480–492 行，**硬编码**，不可通过 DT/`in_accel_mount_matrix` 覆盖）：

```c
/* SMGR reports values for 3-axis sensors in north-east-down coordinates */
static const struct iio_mount_matrix qcom_smgr_iio_mount_matrix = {
	.rotation = {
		"0", "-1", "0",
		"-1", "0", "0",
		"0", "0", "1"
	}
};
```

`qcom_smgr_accel.c` 的通道（决定 udev 能否识别为 `iio-buffer-accel`）：三个 modified 通道 `IIO_ACCEL`/`X,Y,Z`，`realbits=32, storagebits=32, endianness=IIO_LE`，外加 `IIO_TIMESTAMP`；`devm_iio_kfifo_buffer_setup(..., &qcom_smgr_buffer_ops)`，使能缓冲时 `qcom_smgr_sensor_postenable()` → `qcom_smgr_request_buffering(..., true)` 向 ADSP 发 `BUFFERING ADD`，禁用时 `DELETE`。

需要的内核配置（手机 `/proc/config.gz` 全部已满足，无需重编内核）：

```
CONFIG_QCOM_SNS_REG=m
CONFIG_IIO_QCOM_SMGR=m
CONFIG_IIO_QCOM_SMGR_ACCEL=m   CONFIG_IIO_QCOM_SMGR_GYRO=m
CONFIG_IIO_QCOM_SMGR_MAG=m     CONFIG_IIO_QCOM_SMGR_PROX=m
CONFIG_IIO_QCOM_SMGR_PRESSURE=m
CONFIG_QRTR=m                  CONFIG_QRTR_SMD=m
CONFIG_QCOM_QMI_HELPERS=m      CONFIG_QCOM_Q6V5_PAS=m
CONFIG_IIO_BUFFER=y            CONFIG_IIO_KFIFO_BUF=m (随 accel 模块自动)
```

### 2.4 与 postmarketOS / libssc 路线的关系

| SoC 代际 | 传感器核心位置 | 用户态取数方式 | 与 osborn 关系 |
| --- | --- | --- | --- |
| MSM8996/8998 等（PMOS wiki "Generation 1"） | 独立 SLPI（`dsps`），QMI Sensor Manager | 用户态 `sns-reg` 守护 + QMI（或主线 `qcom_smgr`） | 参考；`sdm660-mainline` 把 sns-reg 搬进内核 |
| **SDM660 系（本机）** | **ADSP（`lpass`）内 SSC**，QMI Sensor Manager（0x0100 v1 inst 50） | **主线内核 `qcom_smgr` + `qcom_sns_reg` → 标准 IIO**；用户态 `iio-sensor-proxy` | ✅ 本报告路线 |
| SDM845 及更新（PMOS wiki "Generation 2"） | 独立 SLPI，fastrpc | `hexagonrpcd` + libssc（protobuf over QMI）+ `ssccli`/`iio-sensor-proxy` 的 ssc 后端 | ❌ 不适用；本机无需 `libssc`/`ssccli`/`hexagonrpcd`/`/dev/fastrpc-*` |

- postmarketOS wiki [Qualcomm Snapdragon Sensor Core](https://wiki.postmarketos.org/wiki/Qualcomm_Snapdragon_Sensor_Core) 描述的是上述两条路线，页面还没提 sdm660-mainline 的 in-kernel `qcom_smgr`；`sdm660-mainline` 的进展主要在 GitHub PR/issue（见 §6）。
- `iio-sensor-proxy 3.9` 的 Arch 包依赖 `libssc`，但那是给 SDM845+ 的 SSC 后端用的；本机自动走 udev 规则里的 `iio-buffer-accel`（匹配 `scan_elements/in_accel_x_en` 等），不会碰 libssc。
- 手机的 `CONFIG_QCOM_SSC_BLOCK_BUS=y` 与本路线无关（那是别的子系统驱动）。
- 上游测试记录（PR #82/#117 评论）：lavender、clover-plus、whyred、sony-pioneer（sdm630）、asus-x00td 均正常枚举，minlexx：*"So far works with no issues on all devices that I have."*；issue #261（2026-11）还确认在 lavender 上 `iio-sensor-proxy` 能识别 prox/light。PR #96 的 kernel hang 讨论定位在 GPU/adreno，不是传感器。

### 2.5 AP 侧 I²C/SPI 直驱可行性

**不可行**，理由见 §1.2：传感器在 SSC 的 I²C 上，AP 的 BLSP I²C 没有它们；原厂 DTB/主线 DTS 均无对应节点；`sensors.ssc.so` 也是通过 QMI 与 ADSP 通信，而不是 AP 驱动芯片。即使硬件巧合挂在 AP 上，也缺中断/供电/复位引脚资料。唯一在 AP I²C4 的光感 NXU8010（0x44）无主线驱动且与旋转无关。

### 2.6 固件提取（只读、不挂载、不改 Android）

`debugfs` 已装在手机上，可直接从块设备读 ext4：

```bash
# 1) 在主机/WSL 上先做一份备份（只读 cat persist 分区，不写手机）
SSH="ssh -i ~/.ssh/osborn_key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@172.16.42.1"
$SSH "debugfs -R 'cat /sensors/sns.reg' /dev/mmcblk1p35 2>/dev/null" > osborn-sns.reg
ls -l osborn-sns.reg && sha256sum osborn-sns.reg
# 期望：25468 字节；5d3b0da3f504f27f74a4dddb8c886a0205a518f9499dcddb2e6ac55dd2cf1c3a
# 注意：手机偶尔 IO 卡；这只是一次 25 KB 读取，很轻。
```

（如果 `No route to host`：先在 Windows 侧清 ARP：`Remove-NetNeighbor -InterfaceIndex 63 -AddressFamily IPv4 -ErrorAction SilentlyContinue`，再连。）

---

## 3. 用户态自动旋转方案

### 3.1 三条路线对比

| 路线 | 做法 | 优点 | 缺点 | 结论 |
| --- | --- | --- | --- | --- |
| **A. iio-sensor-proxy + 自写 Python 守护（推荐）** | `pacman -S iio-sensor-proxy`；守护进程订阅系统总线 `net.hadess.SensorProxy` 的 `AccelerometerOrientation`，稳定窗口后调 `osborn-rotate` | 包在 ALARM 源；缓冲读取/mount matrix/阈值回滞/claim 管理全现成；守护仅 ~260 行；`python-gobject`、`python-dbus` 已在手机 | 多一个常驻 systemd 服务（内存几 MB）；`iio-sensor-proxy` 只做瞬时判定（无时间稳定窗口），稳定窗口由守护做；默认按驱动最高 ODR 采样，需要守护限频 | ✅ 主推 |
| B. 脱离 iio-sensor-proxy，自己读 IIO buffer | Python/C 直接操作 `/sys/bus/iio/devices/iio:deviceN/scan_elements/*_en`、`buffer/enable`、`buffer/length`，`read(/dev/iio:deviceN)` 解析 3×s32+timestamp，自己应用 mount matrix 和 atan2 判定 | 少一个包/服务；完全掌控采样率与去抖 | 要自己解析 IIO 二进制、处理 mount matrix、重连、崩溃恢复；ADSP/驱动重载后设备重编号；工作量和坑明显更多 | 备选（若 A 的 D-Bus/兼容性出问题） |
| C. 直接读 sysfs `in_accel_x_raw` 轮询 | `cat /sys/bus/iio/devices/iio:deviceX/in_accel_x_raw` | 最简单 | **不可行**：`qcom_smgr` 的 `read_raw` 没有 `IIO_CHAN_INFO_RAW`，没有该属性；只支持缓冲模式 | ❌ |

### 3.2 iio-sensor-proxy 3.9 在 osborn 上的工作方式（源码级）

- 上游：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy>（tag `3.9`；GitHub `hadess/iio-sensor-proxy` 已归档在 2.8，不是最新）。Arch 打包 `3.9-1`（PKGBUILD：<https://gitlab.archlinux.org/archlinux/packaging/packages/iio-sensor-proxy/-/blob/main/PKGBUILD>，`depends` 含 `libssc`）；ALARM aarch64 页面确认 `iio-sensor-proxy 3.9-1`、`libssc 0.4.4-1`、`iio-utils 7.4-1`、`python-gobject 3.58.2-1`。
- udev 规则 `data/80-iio-sensor-proxy.rules`：`SUBSYSTEM=="iio", TEST=="scan_elements/in_accel_x_en", TEST=="scan_elements/in_accel_y_en", TEST=="scan_elements/in_accel_z_en", ENV{IIO_SENSOR_PROXY_TYPE}+="iio-buffer-accel"` → `ENV{SYSTEMD_WANTS}+="iio-sensor-proxy.service"`。
- `drv-iio-buffer-accel.c`：`iio_buffer_accel_discover()` 会临时 enable 缓冲 → `is_buffer_usable()` → 再禁用；`ClaimAccelerometer()` 时 `enable_ring_buffer()` 打开 `buffer/enable` 和 `scan_elements/*_en`，从 `/dev/iio:deviceX` 读样本；`ReleaseAccelerometer()` 关闭（所以不 claim 就不耗电）。`get_trigger_name()` 找不到触发时只警告并跳过（`qcom-smgr-accel` 无硬件触发，kfifo 由驱动直接 push，没问题）。
- 采样率：`iio_fixup_sampling_frequency()` 只在当前 `*_sampling_frequency < 10 Hz` 时才写它（取支持值 ≥10 Hz），否则保持原值；而 `qcom_smgr` 默认 `cur_sample_rate = max_sample_rate`（传感器最高 ODR，可能 100–800 Hz），**所以守护进程在 Claim 前主动写 20 Hz**（见 §3.7）。
- 方向计算 `src/orientation.c`：`orientation_calc()` 以 35° 为横竖阈值、5° 为同轴防抖；输入是应用 `in_accel_mount_matrix` 之后的 x/y/z。测试向量（`test-orientation.c`）：`(0,-1G,0)=normal`、`(+1G,0,0)=left-up`、`(-1G,0,0)=right-up`、`(0,+1G,0)=bottom-up`。
- mount matrix 来源（README "Accelerometer orientation"）：优先 udev `ACCEL_MOUNT_MATRIX`，其次 sysfs `in_accel_mount_matrix` / `in_mount_matrix` / `mount_matrix`。`qcom_smgr` 通过 `IIO_MOUNT_MATRIX(IIO_SHARED_BY_DIR, qcom_smgr_iio_get_mount_matrix)` 导出固定矩阵 `0,-1,0; -1,0,0; 0,0,1`（“SMGR reports values in north-east-down coordinates”）。

**D-Bus 接口**（`src/net.hadess.SensorProxy.xml`，系统总线）：

- Bus name：`net.hadess.SensorProxy`；Object path：`/net/hadess/SensorProxy`；Interface：`net.hadess.SensorProxy`
- 属性：`HasAccelerometer`（`b`）、`AccelerometerOrientation`（`s`：`undefined` / `normal` / `bottom-up` / `left-up` / `right-up`）、`AccelerometerTilt`（`s`）；另有 `HasAmbientLight`/`LightLevel`、`HasProximity`/`ProximityNear`、Compass 接口（`net.hadess.SensorProxy.Compass`）
- 方法：`ClaimAccelerometer()`、`ReleaseAccelerometer()`、`ClaimLight()`/`ReleaseLight()`、`ClaimProximity()`/`ReleaseProximity()`、`ClaimCompass()`/`ReleaseCompass()`
- 信号：标准 `org.freedesktop.DBus.Properties.PropertiesChanged`（`AccelerometerOrientation` 变化时）

命令行验证（装好后）：

```bash
systemctl status iio-sensor-proxy.service
monitor-sensor --accel        # iio-sensor-proxy 自带测试客户端，打印 "Accelerometer orientation changed: normal" 等
# 或者：
gdbus introspect --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy
gdbus call --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy \
  --method org.freedesktop.DBus.Properties.Get net.hadess.SensorProxy AccelerometerOrientation
```

### 3.3 方向映射与校准（关键，必须实测）

- 已知映射（来自 [omamobile/omamobile `packages/omamobile-sensors/lib/autorotate.py`](https://github.com/omamobile/omamobile/blob/main/packages/omamobile-sensors/lib/autorotate.py) 的 `TRANSFORMS = {'normal': 0, 'left-up': 1, 'bottom-up': 2, 'right-up': 3}`，注释 "the way iio-hyprland does"；`osborn-rotate` 的编号：`normal→0, right→1, inverted→2, left→3`）：

| iio-sensor-proxy 报告 | Hyprland `transform` | `osborn-rotate` 参数 | 期望物理姿态（手机屏幕朝向自己） |
| --- | --- | --- | --- |
| `normal` | 0 | `normal` | 竖握（natural portrait，听筒在上） |
| `left-up` | 1 | `right` | 顶部朝右（横屏，与当前 `monitors.lua transform=1` 对应） |
| `bottom-up` | 2 | `inverted` | 倒置（听筒在下） |
| `right-up` | 3 | `left` | 顶部朝左（另一方向横屏） |

- **校准步骤（首次一定做）**：装好 iio-sensor-proxy、加载 `qcom_smgr_accel` 后，在前台运行 `monitor-sensor --accel`，依次把手机摆成上面 4 种姿态（每种停 2–3 秒），记录它实际打印的字符串。由于 `qcom_smgr` 的 mount matrix 是硬编码的（且 SMGR 的 NED 轴与屏幕自然方向的对应关系未经 osborn 实测），**打印的字符串可能是上表的一个旋转/翻转排列**，例如竖握却报 `left-up`、右侧横握报 `normal` 等。
  - 修复：只改守护进程的 `ORIENT` 字典（把“实测得到该姿态的字符串”映射到正确的 `(action, transform)`），任何一致的方向错位/镜像都能用重排解决；不要改 `osborn-rotate` 或 `monitors.lua` 的现有语义。
  - 若某个姿态报 `undefined` 或不更新：检查 `dmesg`、IIO 缓冲是否被其它进程占用，以及 §3.1 路线 C 的说明（不能直接读 sysfs raw）。
- 当前手机 `monitors.lua` 是 `transform = 1`（横屏）。守护启动后若手机竖着（报告 `normal`），1.5 秒后会调用 `osborn-rotate normal` 回到 0——这是预期行为。

### 3.4 守护进程 `osborn-autorotate`（完整源码）

- 安装位置：`/usr/local/bin/osborn-autorotate`（`chmod 755`，root 所有）
- 运行身份：**root 系统服务**（`osborn-rotate` 内部要用 `runuser -u osborn`，需要 root；iio-sensor-proxy 在系统总线上）
- 依赖：`python`（`/usr/bin/python3`）、`python-gobject`（`gi` 的 Gio/GLibUnix，手机已装）、`iio-sensor-proxy`、`/bin/sh` 调 `osborn-rotate`。**不需要** `python-dbus`；不需要网络。
- 文件也保存在：`C:/Users/mei/AppData/Local/Temp/opencode/osborn-autorotate`（主机侧，可直接 `scp`）。本代码仅通过 `python3 -m py_compile` 语法检查，未在手机/硬件上执行过（见 §4 的 dry-run 步骤）。

```python
#!/usr/bin/env python3
# /usr/local/bin/osborn-autorotate
# 坚果 Pro 2 (osborn) 自动旋转守护进程：
#   iio-sensor-proxy (系统总线 net.hadess.SensorProxy)
#     -> 去抖/稳定窗口 -> 复用 /usr/local/bin/osborn-rotate
# 用法:
#   osborn-autorotate                 # 前台运行（systemd 用）
#   osborn-autorotate lock|unlock     # 临时锁定/恢复自动旋转（/run/osborn-autorotate.lock）
#   osborn-autorotate status          # 查看锁定状态与当前 transform
import argparse
import glob
import os
import subprocess
import signal
import sys

import gi
gi.require_version('Gio', '2.0')
gi.require_version('GLibUnix', '2.0')
from gi.repository import Gio, GLib, GLibUnix

NAME = 'net.hadess.SensorProxy'
PATH = '/net/hadess/SensorProxy'
IFACE = 'net.hadess.SensorProxy'
ROTATE = os.environ.get('OSBORN_ROTATE', '/usr/local/bin/osborn-rotate')
HYPR_DIR = os.environ.get('OSBORN_HYPR_DIR', '/run/user/1001/hypr')
LOCK = os.environ.get('OSBORN_AUTOROTATE_LOCK', '/run/osborn-autorotate.lock')
STABLE_SECONDS = 1.5      # 方向需连续保持这么久才触发
POLL_HYPRLAND_SECONDS = 5 # Hyprland 会话尚未就绪时的重试间隔
ACCEL_HZ = 20             # 采样率上限（qcom_smgr 默认用传感器最高 ODR，耗电）

# iio-sensor-proxy 方向 -> (osborn-rotate 参数, Hyprland transform)
# 与 omamobile-autorotate / iio-hyprland 一致: normal 0, left-up 1, bottom-up 2, right-up 3
# 若实测方向与物理姿态不符（例如竖握却报 left-up），只需重排本表（见报告校准步骤）。
ORIENT = {
    'normal':    ('normal',   0),
    'left-up':   ('right',    1),
    'bottom-up': ('inverted', 2),
    'right-up':  ('left',     3),
}


def log(msg):
    print(f'osborn-autorotate: {msg}', file=sys.stderr, flush=True)


def hyprland_ready():
    return bool(glob.glob(os.path.join(HYPR_DIR, '*')))


def rotate_cmd(*args, timeout=8):
    try:
        return subprocess.run([ROTATE, *args], capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as e:
        log(f'{ROTATE} {args}: {e}')
        return None


def current_transform():
    if not hyprland_ready():
        return None
    r = rotate_cmd('status')
    if r is None or r.returncode != 0:
        return None
    try:
        return int(r.stdout.strip().splitlines()[-1])
    except (ValueError, IndexError):
        return None


def cap_sampling_rate(hz=ACCEL_HZ):
    for dev in glob.glob('/sys/bus/iio/devices/iio:device*'):
        try:
            with open(os.path.join(dev, 'name')) as f:
                if f.read().strip() != 'qcom-smgr-accel':
                    continue
            for attr in ('in_accel_sampling_frequency', 'sampling_frequency'):
                p = os.path.join(dev, attr)
                if os.path.exists(p):
                    with open(p, 'w') as f:
                        f.write(str(hz))
                    log(f'采样率 {p} = {hz} Hz')
        except OSError as e:
            log(f'设置采样率失败 {dev}: {e}')


class Rotator:
    def __init__(self, args):
        self.stable = args.stable
        self.dry_run = args.dry_run
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
        self.proxy = Gio.DBusProxy.new_sync(
            self.bus, Gio.DBusProxyFlags.NONE, None, NAME, PATH, IFACE, None)
        self.proxy.connect('g-properties-changed', self._on_props)
        self.proxy.connect('g-name-owner-notify', lambda *_: self._on_owner())
        self.claimed = False
        self.locked = os.path.exists(LOCK)
        self.orientation = self._prop('AccelerometerOrientation')
        self.last_set = current_transform()   # 守护进程启动时的当前 transform
        self.suppressed = None   # 手动改过屏幕后，暂停自动旋转直到设备转到别的方向
        self.pending = None
        self.timer = 0
        self.lock_mon = Gio.File.new_for_path(LOCK).monitor_file(
            Gio.FileMonitorFlags.NONE, None)
        self.lock_mon.connect('changed', lambda *_: self._on_lock())

    # ---- D-Bus helpers -------------------------------------------------
    def _prop(self, name):
        v = self.proxy.get_cached_property(name)
        return v.unpack() if v is not None else None

    def _call(self, method):
        try:
            self.proxy.call_sync(method, None, Gio.DBusCallFlags.NONE, 5000, None)
            return True
        except GLib.Error as e:
            log(f'{method}: {e.message}')
            return False

    def _on_owner(self):
        if not self.proxy.get_name_owner():
            self.claimed = False
            return
        if self._prop('HasAccelerometer') and not self.locked:
            self._claim()

    def _claim(self):
        if self.claimed:
            return
        if not self._prop('HasAccelerometer'):
            log('iio-sensor-proxy 报告没有加速度计')
            return
        if not self.dry_run:
            cap_sampling_rate()
        self.claimed = self._call('ClaimAccelerometer')
        if self.claimed:
            log('已 ClaimAccelerometer')
            self._observe(self._prop('AccelerometerOrientation'))

    def _release(self):
        if self.claimed and self._call('ReleaseAccelerometer'):
            self.claimed = False
            log('已 ReleaseAccelerometer（锁定）')
        self._cancel()

    # ---- 锁 & 属性变化 ---------------------------------------------------
    def _on_lock(self):
        locked = os.path.exists(LOCK)
        if locked == self.locked:
            return
        self.locked = locked
        if locked:
            self._release()
        else:
            log('解锁自动旋转')
            self._claim()

    def _on_props(self, _proxy, changed, _invalidated):
        changed = changed.unpack()
        if 'AccelerometerOrientation' in changed:
            self.orientation = changed['AccelerometerOrientation']
            if self.claimed and not self.locked:
                self._observe(self.orientation)
        if 'HasAccelerometer' in changed and changed['HasAccelerometer']:
            self._on_owner()

    # ---- 去抖 / 稳定窗口 -------------------------------------------------
    def _cancel(self):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0
        self.pending = None

    def _observe(self, orientation):
        if orientation not in ORIENT:
            log(f'忽略方向 {orientation!r}')
            self._cancel()
            return
        if self.suppressed and orientation != self.suppressed:
            log(f'方向变为 {orientation}，解除手动暂停')
            self.suppressed = None
        if self.suppressed == orientation:
            return  # 停留在用户手动设置时的姿态：不抢回
        self._cancel()
        self.pending = orientation
        self.timer = GLib.timeout_add(int(self.stable * 1000), self._commit)

    def _commit(self):
        self.timer = 0
        orientation = self.pending
        if not orientation or self.locked or not self.claimed:
            return False
        if orientation not in ORIENT or self.orientation != orientation:
            return False
        if self.suppressed == orientation:
            return False
        action, want = ORIENT[orientation]
        cur = current_transform()
        if cur is None:
            # Hyprland 还没起来（自动登录/加载配置中），稍后再试
            self.timer = GLib.timeout_add_seconds(POLL_HYPRLAND_SECONDS, self._commit)
            return False
        if self.last_set is not None and cur != self.last_set:
            # 当前 transform 不是本守护进程上次设置的 -> 用户手动旋转过（osborn-rotate / wvkbd ↻）
            self.last_set = cur
            if cur != want:
                self.suppressed = orientation
                log(f'检测到手动旋转 (当前 transform={cur})，暂停自动旋转直到设备转向其它方向')
                return False
        if cur == want:
            self.last_set = want
            return False
        log(f'方向 {orientation} 稳定 {self.stable:g}s -> osborn-rotate {action} (transform {want})')
        if self.dry_run:
            self.last_set = want
            return False
        r = rotate_cmd(action)
        if r is not None and r.returncode == 0:
            self.last_set = want
        else:
            log(f'osborn-rotate 失败: {r.stderr.strip() if r else "timeout"}')
        return False


def ctl(cmd):
    if cmd == 'lock':
        open(LOCK, 'w').close()
        print('osborn-autorotate: 已锁定（屏幕保持当前方向）')
    elif cmd == 'unlock':
        try:
            os.unlink(LOCK)
        except FileNotFoundError:
            pass
        print('osborn-autorotate: 已解锁（恢复自动旋转）')
    elif cmd == 'status':
        state = 'locked' if os.path.exists(LOCK) else 'auto'
        print(f'lock={state} transform={current_transform()}')
    else:
        raise SystemExit(f'unknown command {cmd}')


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--stable', type=float, default=STABLE_SECONDS,
                    help='方向需稳定的秒数（默认 %(default)s）')
    ap.add_argument('--dry-run', action='store_true', help='只打印不调用 osborn-rotate')
    args = ap.parse_args(argv)
    rot = Rotator(args)
    if rot.locked:
        log('锁定文件存在：暂不自动旋转')
    elif rot._prop('HasAccelerometer'):
        rot._claim()
    loop = GLib.MainLoop()
    GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, loop.quit)
    GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, loop.quit)
    loop.run()
    return 0


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] in ('lock', 'unlock', 'status'):
        ctl(sys.argv[1])
    else:
        sys.exit(main())
```

行为说明：

| 机制 | 实现 |
| --- | --- |
| Claim/释放 | 服务出现且未锁定时调 `ClaimAccelerometer()`；锁定文件出现时 `ReleaseAccelerometer()`（ADSP 停止推流），解锁后再 claim |
| 去抖/稳定窗口 | 每次 `AccelerometerOrientation` 变化重置 `--stable`（默认 1.5 s）定时器；到点且当前属性仍等于待定值才动作 |
| 忽略 `undefined` | 不动作，保持当前 transform |
| 复用 `osborn-rotate` | 只调用 `/usr/local/bin/osborn-rotate <action>`（写 `monitors.lua` 并 `hyprctl reload`），保证持久化与 wvkbd 横竖布局自动切换仍然生效；`current` 用 `osborn-rotate status` 读取 |
| 手动旋转让位 | 记录自己上次设置的 transform；若发现当前 transform 被别人改了（手动跑 `osborn-rotate` 或 wvkbd `↻` 键），且与期望不同 → 记 `suppressed = 当前传感器方向`，只要设备还停在这个姿态就不抢回；设备转到别的方向并稳定后自动恢复自动旋转 |
| 锁定开关 | `osborn-autorotate lock` 创建 `/run/osborn-autorotate.lock`（tmpfs，重启失效）；`unlock` 删除；`status` 查看。守护用 `GFileMonitor` 监听锁文件 |
| Hyprland 未就绪 | `current_transform()` 先检查 `/run/user/1001/hypr/*` 存在（因为 `osborn-rotate status` 在 Hyprland 未起时会误返回 0）；未就绪则 5 s 后重试 |
| 采样率上限 | Claim 前找到 `name == qcom-smgr-accel` 的 IIO 设备，写 `in_accel_sampling_frequency`（或 `sampling_frequency`）= 20 Hz（`qcom_smgr` 支持 1..max 范围写；细节见 §3.7） |
| 测试/调试 | `--dry-run`（只打日志不调 `osborn-rotate`，也不写 sysfs）、`--stable 0.3`；环境变量 `OSBORN_ROTATE` / `OSBORN_HYPR_DIR` / `OSBORN_AUTOROTATE_LOCK` 可在主机 mock 测试时覆盖路径 |
| 锁屏保持竖屏（可选） | 未实现（纯 Omarchy 4.5.0 是否提供 `omarchy-shell lock isLocked` 未验证）。若需要，可仿照 `omamobile-autorotate` 的 `shell_locked()` 在锁屏时强制 `transform=0`、解锁后恢复；不影响自动旋转主功能 |

### 3.5 systemd、modules-load 与安装命令

**（1）安装 iio-sensor-proxy 与工具（在手机 root shell 里）**

```bash
pacman -S --needed iio-sensor-proxy iio-utils      # iio-utils 提供 lsiio / iio_generic_buffer，可选
systemctl enable --now iio-sensor-proxy.service    # 也可以靠 udev SYSTEMD_WANTS 自动拉起
```

**（2）加载传感器模块**：编辑 `/etc/modules-load.d/osborn.conf`（现有 5 行之后追加）：

```
qcom_smgr
qcom_smgr_accel
qcom_smgr_gyro
qcom_smgr_mag
# 可选：qcom_smgr_prox  qcom_smgr_pressure
```

> 模块加载早于 ADSP 启动也没关系：`qcom_smgr` 是 `qrtr_driver`，ADSP 把 `SNS_SMGR` 服务注册到 QRTR 时才会 probe；`qcom_smgr_accel/gyro/mag` 分别依赖 `qcom_smgr`、`sns_smgr`、`qrtr_smd`、`qrtr`、`qmi_helpers`（见手机 `modules.dep`）。

**（3）安装守护进程与 unit**

```bash
install -m 755 osborn-autorotate /usr/local/bin/osborn-autorotate

cat >/etc/systemd/system/osborn-autorotate.service <<'EOF'
[Unit]
Description=Osborn accelerometer auto-rotation (iio-sensor-proxy -> osborn-rotate)
After=iio-sensor-proxy.service graphical.target
Wants=iio-sensor-proxy.service

[Service]
Type=simple
ExecStart=/usr/local/bin/osborn-autorotate --stable 1.5
Restart=on-failure
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=graphical.target
EOF

systemctl daemon-reload
# 先手动 dry-run 观察（不实际旋转），确认日志方向后再 enable：
# /usr/local/bin/osborn-autorotate --dry-run --stable 0.3
systemctl enable --now osborn-autorotate.service
journalctl -u osborn-autorotate -f
```

**（4）日常控制**

```bash
osborn-autorotate lock      # 锁定自动旋转（屏幕保持当前方向；释放加速度计）
osborn-autorotate unlock    # 恢复自动旋转
osborn-autorotate status    # lock=auto|locked transform=N
# 手动旋转仍用原脚本：
osborn-rotate left          # transform 3；守护会把它当作手动设置，直到你换一个姿态
```

### 3.6 与现有 `osborn-rotate`、wvkbd `↻` 键、Hyprland/Omarchy 的关系

- `osborn-rotate` 当前实现（手机 `/usr/local/bin/osborn-rotate`，仓库 `files/bin/osborn-rotate`）：`status` 读取 `hyprctl monitors` 里 `DSI-1` 的 `transform:`；动作 `normal|right|inverted|left` 重写 `~/.config/hypr/monitors.lua` 第 8 行的 `hl.monitor({...})` 里的 `transform = N`（N=0 时省略），`chown osborn:osborn` 后 `hyprctl reload`。
- 因为它每次 `hyprctl reload` 会重新加载 Omarchy 的整个 Hyprland 配置，**不建议守护进程直接 `hyprctl keyword monitor DSI-1,transform,N`**（不会持久化，且可能与 `monitors.lua` 不一致）；复用 `osborn-rotate` 最稳。若嫌 `hyprctl reload` 重，可给 `osborn-rotate` 加一个 `--fast` 分支改用 `hyprctl eval`（OmaMobile 用 `hl.monitor(...)` + `hyprctl eval`），属于后续优化。
- wvkbd 的 `↻` 键执行 `/usr/local/bin/osborn-rotate toggle`（`docs/12`）。守护看到 transform 被外部改动会暂停自动旋转（`suppressed`），直到手机转到其它姿态并稳定 ≥1.5 s；因此“手动横屏看视频”不会被立刻转回竖屏。
- 触控：当前 `osborn-rotate` 只改显示器 transform，触控由 Hyprland 按输出映射处理（项目现已验证横屏可用）。若未来发现横屏触控坐标不对，参照 `omamobile-autorotate.py` 的 `apply()` 追加 `hl.config({ input = { touchdevice = { transform = N, output = "DSI-1" } } })`，并在 `osborn-rotate` 里统一处理。
- 锁屏：Omarchy 4.5.0 的锁屏实现与 OmaMobile 不同，`osborn-autorotate` 默认不处理锁屏（锁屏时旋转也无害；若要固定竖屏，可按 §3.4 备注扩展）。
- systemd 单元顺序：`osborn-autorotate.service` 在 `graphical.target` 之后启动；`getty@tty1` 自动登录 + `.bash_profile` 拉起 Hyprland 是异步的，所以守护用 `hyprland_ready()` 重试，而不是假设 `graphical.target` 时 Hyprland 已就绪。
- `osborn` 用户有 `NOPASSWD: ALL`（`/etc/sudoers.d/10-osborn`），如果更想用用户级 Hyprland autostart 运行守护（`o.launch_on_start(...)` + `sudo osborn-rotate`），也可行；但系统服务更简单、不依赖会话环境，且 `osborn-rotate` 本身自带 `runuser`。

### 3.7 功耗与采样率

- `qcom_smgr_request_buffering()` 在 `enable=true` 时：`sample_rate = native_sample_rates[last]`（若 > max_sample_rate 则取 max），`report_rate = sample_rate * 65536`，每条 QMI indication 一个样本。即**默认以传感器最高 ODR 推流**（加速度计常见 100–800 Hz），常驻 Claim 会让 ADSP 和 AP 长期高频唤醒，对电池不友好。
- `qcom_smgr_iio_write_raw()` 对 `IIO_CHAN_INFO_SAMP_FREQ` 直接 `priv->sensor->data_types[0].cur_sample_rate = val;`，若缓冲已启用则立即重发 buffering 请求（`postenable`）。`qcom_smgr_iio_read_avail()` 给出范围 `1..max`。所以守护在 Claim 之前把 `in_accel_sampling_frequency` 写成 `20`（单位 Hz）即可；ADSP 若不支持 20 会四舍五入到邻近档位，可在 `monitor-sensor` 下确认仍能及时响应。
- `iio_fixup_sampling_frequency()` 看到 `>= 10 Hz` 不会改它；若守护先写 20 再 Claim，首次 buffering 请求即按 20 Hz。
- 进一步省电（可选）：`iio-sensor-proxy` 只在有客户端 Claim 时启用缓冲；可以让守护在屏幕关闭时 `ReleaseAccelerometer`、亮屏再 `Claim`（例如轮询 `/sys/class/drm/card0-DSI-1/dpms` 或接入 `hypridle` 事件），但会增加复杂度，先不做。
- 内存占用：iio-sensor-proxy（C/GLib）约数 MB，Python 守护约 15–25 MB RSS（手机 3.6 GB 可用内存，当前可用约 1.9 GB）。

---

## 4. 验证步骤（最小步、只读→只写 rootfs→可回退）

> 原则：每一步只加一个变量；能在不重启的情况下验证就先不重启；任何改 rootfs 的步骤先留备份与回退命令。**不要在手机上替别的任务执行这些写入**——以下是给主任务/用户的操作单。

### Stage 0 · 已完成（只读检查）

- [x] `uname -r` = `7.4.0-sdm660`；ADSP running；`cdsp` offline（无关）。
- [x] 模块存在：`qcom_sns_reg.ko.zst`、`qcom_smgr.ko.zst`、`sns_smgr.ko.zst`、`qcom_smgr_accel/gyro/mag/prox/pressure.ko.zst`。
- [x] `/proc/config.gz` 含 §2.3 的配置。
- [x] persist `/sensors/sns.reg` 存在（25468 B，sha256 `5d3b0da3…`）。
- [x] 基线 `dmesg`：`qcom_sns_reg … Failed to load fw from: qcom/sensors/sns.reg*` / `probe failed -ENOENT`。
- [x] 当前 `/sys/bus/iio/devices/` 只有 PMIC ADC。

### Stage 1 · 安装注册表固件（先不重启，在线试）

```bash
# 在手机上（root）：
mkdir -p /lib/firmware/qcom/sensors
# 直接从 p35 只读提取（debugfs dump 只读块设备，写目标文件到 rootfs）：
debugfs -R "dump /sensors/sns.reg /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn" /dev/mmcblk1p35
# 若 dump 命令报已存在，先 rm 目标文件再试；或从主机 scp 备份文件
chmod 644 /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn
ls -l /lib/firmware/qcom/sensors/ && sha256sum /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn
# 期望 25468 字节 / 5d3b0da3f504f27f74a4dddb8c886a0205a518f9499dcddb2e6ac55dd2cf1c3a

# 在线让 qcom_sns_reg 重新探测（ADSP 仍在运行；之前 probe 失败没有绑定设备，refcount=0）：
rmmod qcom_sns_reg && modprobe qcom_sns_reg
dmesg | tail -20 | grep -iE 'sns|smgr'   # 期望：qcom_sns_reg 成功加载 fw（不再 probe failed）；
                                           # 若 ADSP 的 registry 客户端会重试，还会看到它的 group 请求日志
# 加载核心驱动看是否已能枚举：
modprobe qcom_smgr && dmesg | tail -30 | grep -iE 'qcom_smgr|smgr|sns'
```

- **如果在线试就出现 `qcom_smgr … 0x00,0: <vendor> <name>` 列表**：直接进入 Stage 2（连重启都省了）。如果只看到 `qcom_sns_reg` 加载 fw 成功但没有任何 `smgr` 输出：说明 ADSP 已在开机时放弃取注册表，需要走下面的正常重启。
- **回退（未重启阶段）**：`rm -f /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn && rmmod qcom_sns_reg && modprobe qcom_sns_reg` 即回到 Stage 0 基线。

### Stage 1b · 重启（只有在 Stage 1 在线试无效时）

重启前先装一个**开机自动回退保险**（若 4 分钟内没被取消，自动删固件并重启回基线）：

```bash
cat >/usr/local/sbin/osborn-sensor-rollback <<'EOF'
#!/bin/sh
# 自动回退：移除 trial 的传感器注册表并重启（仅在 osborn-sensor-rollback.timer 未被取消时触发）
rm -f /lib/firmware/qcom/sensors/sns.reg /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn
sync
systemctl reboot
EOF
chmod 755 /usr/local/sbin/osborn-sensor-rollback
cat >/etc/systemd/system/osborn-sensor-rollback.service <<'EOF'
[Unit]
Description=Rollback trial sensor registry and reboot
After=multi-user.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/osborn-sensor-rollback
EOF
cat >/etc/systemd/system/osborn-sensor-rollback.timer <<'EOF'
[Unit]
Description=Auto-rollback sensor registry 4 min after boot unless cancelled
[Timer]
OnBootSec=4min
AccuracySec=10s
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now osborn-sensor-rollback.timer
sync && systemctl reboot
```

重启回来（1 分钟内）立刻验证并**取消保险**：

```bash
systemctl disable --now osborn-sensor-rollback.timer
dmesg | grep -iE 'sns|smgr' | tail -20
# 期望（成功）：
#   qcom_sns_reg.qcom-sns-reg qcom_common.sns-reg.1: Direct firmware load for qcom/sensors/sns.reg-smartisan,osborn ...
#   （不再有 "failed"；或先试 sns.reg-smartisan,osborn 直接成功）
#   remoteproc remoteproc1: remote processor adsp is now up
modprobe qcom_smgr
dmesg | grep -iE 'smgr' | tail -20
# 期望出现类似（具体字符串以实际硬件为准）：
#   qcom_smgr …: 0x00,0: <Vendor> <Name> Accelerometer
#   qcom_smgr …: 0x0a,0: <Vendor> <Name> Gyroscope
#   qcom_smgr …: 0x14,0: <Vendor> <Name> Magnetometer
#   qcom_smgr …: 0x28,0: … alsprx
```

- 如果 4 分钟内没来得及操作/SSH 不通：timer 到点会自动删固件并重启，回到 Stage 0。**注意**：这只是“软保险”——如果内核在开机阶段就完全硬挂（watchdog 不工作），timer 不会触发；那种情况需要长按电源/硬复位，若仍循环挂死则要用 9008/EDL 或重刷 recovery 恢复（项目已有 EDL 备份与流程）。评估：ADSP 已在运行同一份 `adsp.mbn`，额外只是 QMI 应答注册表，硬挂概率低，但要在操作窗口里保持主机可 SSH 以便确认。
- 若重启后 `dmesg` 出现 `qcom_sns_reg … firmware loaded, error above can be ignored.`（先试 `-smartisan,osborn` 名失败再回退 `sns.reg` 成功也算成功），但随后没有任何 `qcom_smgr` 日志：先 `modprobe qcom_smgr` 再看；仍无则是 ADSP 没枚举出传感器（见 §5 失败路径）。

### Stage 2 · 加载完整 IIO 驱动并直接看数值（不依赖 iio-sensor-proxy）

```bash
modprobe qcom_smgr qcom_smgr_accel qcom_smgr_gyro qcom_smgr_mag
ls /sys/bus/iio/devices/                           # 应多出 qcom-smgr-accel / -gyro / -mag / -prox
for d in /sys/bus/iio/devices/iio:device*; do echo "$d: $(cat $d/name)"; done
D=$(for d in /sys/bus/iio/devices/iio:device*; do [ "$(cat $d/name)" = qcom-smgr-accel ] && echo $d; done)
ls $D; ls $D/scan_elements; cat $D/in_accel_mount_matrix 2>/dev/null; cat $D/in_accel_sampling_frequency_available 2>/dev/null
# 用 iio-utils 直接抓几帧缓冲样本（需 root；会让驱动发 buffering 请求，抓完自动停）：
pacman -S --needed iio-utils
iio_generic_buffer -n qcom-smgr-accel -a -g -c 20   # 或 lsiio 查看设备列表
```

- 期望：`in_accel_mount_matrix` 为 `0, -1, 0; -1, 0, 0; 0, 0, 1`；`iio_generic_buffer` 输出每帧的 x/y/z 与 timestamp；手机静止时某一轴接近 ±9.81（单位 m/s²，scale 1/65536）。若 Stage 2 失败（设备不存在/采样超时），检查 `dmesg` 中 `qcom_smgr … Failed to get available sensors` 或 ADSP 的 `Buffering request failed: 0x…`。

### Stage 3 · 安装 iio-sensor-proxy 并验证 `AccelerometerOrientation`

```bash
pacman -S --needed iio-sensor-proxy
systemctl enable --now iio-sensor-proxy.service
systemctl status iio-sensor-proxy.service --no-pager
# 另一个 SSH 会话或前台：
monitor-sensor --accel
# 按 §3.3 的 4 种姿态逐一测试，记录每个姿态实际打印的 orientation 字符串；
# 也可用：
busctl --system introspect net.hadess.SensorProxy /net/hadess/SensorProxy
```

- 期望：`+++ Accelerometer appeared`，以及 `Accelerometer orientation changed: normal|left-up|bottom-up|right-up`。
- 若 `monitor-sensor` 报找不到加速度计：看 `journalctl -u iio-sensor-proxy -b` 是否有 `Found IIO buffer accelerometer at /sys/bus/iio/devices/iio:deviceX`；没有则 `udevadm info -q all -p $D` 检查 `IIO_SENSOR_PROXY_TYPE` 是否包含 `iio-buffer-accel`（需要 `scan_elements/in_accel_x_en` 等存在），必要时 `udevadm trigger --subsystem-match=iio` 或重启。
- 若方向字符串与物理姿态不符：按 §3.3 记录映射，下面改 `ORIENT`。

### Stage 4 · 部署守护进程（先 dry-run）

```bash
scp osborn-autorotate root@172.16.42.1:/usr/local/bin/osborn-autorotate
ssh root@172.16.42.1 'chmod 755 /usr/local/bin/osborn-autorotate'
# 先只读观察（不调用 osborn-rotate、不写 sysfs）：
ssh root@172.16.42.1 '/usr/local/bin/osborn-autorotate --dry-run --stable 0.3' &
# 在手机上转动 4 个姿态，看 stderr 是否打印：
#   osborn-autorotate: 方向 left-up 稳定 0.3s -> osborn-rotate right (transform 1)
# 且映射符合你的校准结果；Ctrl-C 结束。
# 然后去掉 --dry-run 在手机上实测（前台），确认实际旋转方向正确：
ssh root@172.16.42.1 '/usr/local/bin/osborn-autorotate --stable 1.5'
```

- 注意 `--dry-run` 下仍会 `ClaimAccelerometer`（开始按 20 Hz 推流，只是不写 sysfs、不调 `osborn-rotate`），退出即 Release。
- 对照验收：竖握 1.5 s 内回 `transform=0`；顶部朝右 1.5 s 内 `transform=1`；倒置 `2`；顶部朝左 `3`；中途快速晃动不会触发（窗口重置）；手动 `osborn-rotate toggle` 后保持不动不会被抢回，改换姿态后自动恢复；`osborn-autorotate lock` 后转动屏幕不变，`unlock` 后恢复；`journalctl -u osborn-autorotate` 无反复 `osborn-rotate 失败`。

### Stage 5 · 持久化与重启验收

```bash
# 把 qcom_smgr* 加进 /etc/modules-load.d/osborn.conf（见 §3.5）
# 安装 /etc/systemd/system/osborn-autorotate.service（见 §3.5）
systemctl daemon-reload
systemctl enable --now osborn-autorotate.service
systemctl reboot
# 回来后：
systemctl is-active iio-sensor-proxy osborn-autorotate
journalctl -b -u iio-sensor-proxy -u osborn-autorotate --no-pager | tail -40
dmesg | grep -iE 'qcom_smgr|qcom_sns_reg' | tail -20
lsmod | grep -E 'qcom_smgr|sns_smgr'
```

### 主机侧模拟（可选，不碰手机）

- 语法/逻辑：`python3 -m py_compile osborn-autorotate`（已通过）。
- 纯逻辑测试：把 `ORIENT` 和稳定窗口抽出来单测；或用 `python-dbusmock` 在私有 session bus 上模拟 `net.hadess.SensorProxy` 发 `PropertiesChanged`，配一个 mock 的 `$OSBORN_ROTATE` 脚本（打印参数并假装维护 transform）、`$OSBORN_HYPR_DIR=/tmp/fakehypr`、把 `Gio.BusType.SYSTEM` 改成 `SESSION`（或设 `DBUS_SYSTEM_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS`），运行 `--dry-run` 验证：1.5 s 去抖、快速翻转不触发、手动改动让位、lock/unlock。
- 也可在 WSL Ubuntu 里 `apt install iio-sensor-proxy`，以 root 运行其 `fake-input-accelerometer`（README 的 "Accelerometer testing (without an accelerometer)"），用 `monitor-sensor` 熟悉输出；这只能验证守护对 D-Bus 的消费，不能替代手机上的 IIO 实测。

### 回退

| 阶段 | 回退动作 |
| --- | --- |
| Stage 1 在线试后 | `rm -f /lib/firmware/qcom/sensors/sns.reg-smartisan,osborn; rmmod qcom_sns_reg; modprobe qcom_sns_reg` |
| Stage 1b 重启后（未取消 timer） | 等 4 分钟自动删除固件并重启；或手动 `systemctl disable --now osborn-sensor-rollback.timer` 后自行 `rm -f /lib/firmware/qcom/sensors/sns.reg*` + 重启 |
| Stage 3/5 | `systemctl disable --now osborn-autorotate iio-sensor-proxy`；`rm -f /lib/firmware/qcom/sensors/sns.reg*`；恢复 `/etc/modules-load.d/osborn.conf`；重启后回到当前状态（只有 `osborn-rotate`/Hyprland 照旧） |
| ADSP 故障/音频异常 | `rm -f /lib/firmware/qcom/sensors/sns.reg*` 后重启，ADSP 回到不取注册表的状态；必要时硬复位；EDL 备份兜底 |

---

## 5. 风险、工作量与成功率

| 风险 | 可能性 | 影响 | 缓解 / 说明 |
| --- | --- | --- | --- |
| ADSP 加载注册表后异常（crash/SSR 循环/音频受影响） | 低–中 | 中–高（传感器+音频共用 ADSP；极端情况开机慢/挂） | 先在线试（不重启）；重启前装 4 分钟自动回退 timer 并保持主机 SSH；ADSP 固件与当前运行的同一份，上游多台 sdm660 长期使用 `qcom_smgr` 无此问题；出问题删固件重启即回基线 |
| 硬挂导致 SSH 不可用 | 很低 | 高（需硬复位/EDL） | 软保险对该情况无效；只在能守着 SSH 时操作；不要同时改 DTB/其它子系统 |
| 通用 `sns.reg` 不能让 osborn ADSP 枚举出传感器 | 低–中（~15%） | 高（路线失败） | 先跑 Stage 1–2 验证；若失败，找 EDL 备份中原始 p35 对比；反查 stock `sensors.ssc.so`/其它分区是否另有 osborn 专用注册表；AP 侧无直驱替代 |
| `iio-sensor-proxy` 与 `qcom_smgr` 配合问题（发现不了设备/超时/耗电） | 低–中 | 中 | 先 `iio_generic_buffer` 直接验证缓冲；看 journal；限制 20 Hz；备选路线 B 自己读 `/dev/iio:deviceX` |
| 方向/映射与物理姿态不符 | 中 | 低 | 四姿态 `monitor-sensor` 校准，重排守护 `ORIENT` 字典即可（任意旋转/镜像排列都可映射）；必要时用 raw 数值核对 |
| 与手动旋转/wvkbd `↻`/锁屏冲突 | 低 | 低 | 守护的手动让位 + `lock` 开关；锁屏保持竖屏可选扩展；`wvkbd` 自动跟随布局依赖 `osborn-rotate`，已复用 |
| `hyprctl reload` 每次旋转较重/闪屏 | 中 | 低 | 实测接受即可；必要时给 `osborn-rotate` 加 `hl.monitor + hyprctl eval` 快速路径（参考 OmaMobile `apply()`） |
| 守护进程/服务拖慢系统 | 低 | 低 | Python 守护 ~20 MB；20 Hz 采样；日志仅状态变化；`Restart=on-failure` |

**工作量估计**：Stage 0 已完成；Stage 1（含重启与回退保险）30–60 分钟；Stage 2–3 装包与首次方向验证 30–60 分钟；Stage 4 校准 + 守护实测 1–2 小时；Stage 5 持久化 + 文档归档 30 分钟。合计 **约半天（3–5 小时净操作）**，含排查缓冲 0.5–1 天。

**成功率估计**：
- 加速度计 IIO 设备出现并能在 `iio_generic_buffer` 读出数据：**~85%**（驱动已在上游 sdm660 多机型实测；本机固件/模块/ADSP/注册表全部就位；唯一未知是 osborn 的通用注册表是否匹配 BOM）。
- `iio-sensor-proxy` 正常发布 `AccelerometerOrientation`：在上一项成立时 **~90%**（IIO 缓冲 + mount matrix 路径标准；社区在 sdm660 上已有 iio-sensor-proxy 识别传感器的记录）。
- 守护 + `osborn-rotate` 稳定工作并调好映射：**~95%**（纯软件，可调）。
- 综合“自动旋转日常可用”：**~80%**；即使传感器只出加速度计（无陀螺）也一样可用。

**失败时的兜底**：若 ADSP 路线最终不出传感器，最实际的替代是放弃自动旋转、保留手动 `osborn-rotate` 与 wvkbd `↻`（现状）；不建议在 AP 侧硬写 I²C 驱动（硬件不在 AP 总线，缺少资料，投入产出比极低）。

---

## 6. 参考来源

**sdm660-mainline 内核（传感器栈）**
- 仓库/分支：<https://github.com/sdm660-mainline/linux>（`sdm660-7.4.0`，HEAD `8bd4d00fcc28`，2026-12-26）
- `qcom_sns_reg.c`：<https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/soc/qcom/qcom_sns_reg.c>
- `qcom_smgr.c`：<https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/iio/common/qcom_smgr/qcom_smgr.c>
- `sns_smgr.h` / `sns_smgr.c`：<https://github.com/sdm660-mainline/linux/tree/sdm660-7.4.0/drivers/iio/common/qcom_smgr/qmi>
- `qcom_smgr_accel.c`（及 gyro/magnetometer/proximity/pressure 同目录）：<https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/iio/accel/qcom_smgr_accel.c>
- `qcom_common.c`（sns-reg auxiliary device）：<https://github.com/sdm660-mainline/linux/blob/sdm660-7.4.0/drivers/remoteproc/qcom_common.c>
- PR #57 "In-kernel Sensors Registry QMI service"：<https://github.com/sdm660-mainline/linux/pull/57>；PR #82 "Fresh qcom_smgr"：<https://github.com/sdm660-mainline/linux/pull/82>；PR #73：<https://github.com/sdm660-mainline/linux/pull/73>；PR #60（传感器实测日志）：<https://github.com/sdm660-mainline/linux/pull/60>；PR #117 "Improvements for sensors"：<https://github.com/sdm660-mainline/linux/pull/117>；PR #172 "sns_reg fix"（persist/sns.reg 旁证）：<https://github.com/sdm660-mainline/linux/pull/172>
- Issue #18 "Sensors support"（早期讨论/PMOS 路线）：<https://github.com/sdm660-mainline/linux/issues/18>；Issue #96 "Kernel deadlock/hang/stall"（GPU 相关）：<https://github.com/sdm660-mainline/linux/issues/96>；Issue #195：<https://github.com/sdm660-mainline/linux/issues/195>；Issue #261（PROX_LIGHT 的第二 data type / iio-sensor-proxy）：<https://github.com/sdm660-mainline/linux/issues/261>
- 用户态 sns-reg 参考实现与注册表键定义：<https://gitlab.com/msm8996-mainline/sns-reg>（`map.c`：<https://gitlab.com/msm8996-mainline/sns-reg/-/blob/master/map.c>）

**原厂 Smartisan 内核源码（下游参考）**
- 仓库：<https://github.com/anrui2032/android_kernel_smartisan_sdm660>（branch `lineage-18.1`）
- `arch/arm/boot/dts/qcom/osborn-sdm660-qrd.dts`：<https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/osborn-sdm660-qrd.dts>
- `arch/arm/boot/dts/qcom/sdm660-qrd.dtsi#L143-L146`（`qcom,msm-ssc-sensors`）：<https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm/boot/dts/qcom/sdm660-qrd.dtsi#L143-L146>
- `Documentation/devicetree/bindings/qdsp/msm-ssc-sensors.txt`：<https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/Documentation/devicetree/bindings/qdsp/msm-ssc-sensors.txt>
- `arch/arm64/configs/osborn_defconfig`：<https://github.com/anrui2032/android_kernel_smartisan_sdm660/blob/lineage-18.1/arch/arm64/configs/osborn_defconfig>

**postmarketOS / 上游资料**
- PMOS wiki "Qualcomm Snapdragon Sensor Core"：<https://wiki.postmarketos.org/wiki/Qualcomm_Snapdragon_Sensor_Core>
- pmaports `device-xiaomi-lavender/APKBUILD`（`firmware-xiaomi-lavender`、`msm-firmware-loader`、`soc-qcom-sdm660-rproc`、`linux-postmarketos-qcom-sdm660`）：<https://gitlab.com/postmarketOS/pmaports/-/blob/master/device/testing/device-xiaomi-lavender/APKBUILD>
- pmaports `firmware-xiaomi-lavender/APKBUILD`：<https://gitlab.com/postmarketOS/pmaports/-/blob/master/device/testing/firmware-xiaomi-lavender/APKBUILD>
- pmaports `device-xiaomi-whyred`、`device-xiaomi-clover`：<https://gitlab.com/postmarketOS/pmaports/-/tree/master/device/testing>

**iio-sensor-proxy（3.9）**
- 上游仓库：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy>（tag `3.9`）
- D-Bus 接口定义：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/src/net.hadess.SensorProxy.xml>
- 方向判定：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/src/orientation.c>；测试向量：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/src/test-orientation.c>
- IIO buffer 加速计驱动：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/src/drv-iio-buffer-accel.c>；缓冲工具：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/src/iio-buffer-utils.c>
- udev 规则：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/data/80-iio-sensor-proxy.rules>
- README（mount matrix / 测试）：<https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/blob/3.9/README.md>
- Arch 打包：<https://gitlab.archlinux.org/archlinux/packaging/packages/iio-sensor-proxy/-/blob/main/PKGBUILD>；Arch 包页：<https://archlinux.org/packages/extra/x86_64/iio-sensor-proxy/>（`3.9-1`）
- Arch Linux ARM 包页：<https://archlinuxarm.org/packages/aarch64/iio-sensor-proxy>（`3.9-1`）、<https://archlinuxarm.org/packages/aarch64/libssc>（`0.4.4-1`）、<https://archlinuxarm.org/packages/aarch64/iio-utils>（`7.4-1`）、<https://archlinuxarm.org/packages/aarch64/python-gobject>（`3.58.2-1`）

**Hyprland 方向映射参考实现**
- OmaMobile `omamobile-sensors/lib/autorotate.py`（`TRANSFORMS = {'normal': 0, 'left-up': 1, 'bottom-up': 2, 'right-up': 3}`；rotation-lock 文件；锁屏竖屏）：<https://github.com/omamobile/omamobile/blob/main/packages/omamobile-sensors/lib/autorotate.py>
- OmaMobile `omamobile-sensors/README.md`：<https://github.com/omamobile/omamobile/blob/main/packages/omamobile-sensors/README.md>
- iio-hyprland：<https://github.com/JeanSchoeller/iio-hyprland>
- linux-surface `rotate-screen`（iio-sensor-proxy 客户端示例，X11）：<https://github.com/linux-surface/linux-surface/blob/master/contrib/rotate-screen/rotate-screen>

**项目内文件**
- 现有旋转脚本：`files/bin/osborn-rotate`（手机 `/usr/local/bin/osborn-rotate`）；`docs/12-wvkbd-smartkey.md`（wvkbd `↻` 键调用 `osborn-rotate toggle`）；`files/dts/sdm660-smartisan-osborn.dts`（I²C4 触控/NXU8010、I²C2 MAX98927、I²C6 NFC；`&adsp_pil` `firmware-name = "qcom/sdm660/osborn/adsp.mbn"`）；`docs/04-wifi.md`（固件来源 p16、`adsp.mbn`）；`docs/06-audio.md`（ADSP running）；`files/systemd/osborn-modules-load.conf`、`files/systemd/10-osborn.sudoers`、`files/systemd/osborn-wifi-init.service`（unit 风格参考）
- 建议归档到仓库（供主任务采纳）：`research/gyro-autorotate.md`（本文）、`files/bin/osborn-autorotate`、`files/systemd/osborn-autorotate.service`、`docs/14-sensors-autorotate.md`（精简操作步骤 + 实测映射记录），并更新 `docs/99-status-todo.md` 里 `cdsp -22` 的“与传感器无关”说明。

---

## 附录 A · 手机只读提权命令速查

```bash
# 主机侧（Windows Git Bash / PowerShell 调 WSL）：
wsl.exe -d Ubuntu-26.04 -- bash -c 'ssh -i ~/.ssh/osborn_key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@172.16.42.1 "uname -r"'
# 或把命令写到 /mnt/c/Users/mei/AppData/Local/Temp/opencode/q.sh，再：
MSYS_NO_PATHCONV=1 wsl.exe -d Ubuntu-26.04 -- bash -c 'ssh -i ~/.ssh/osborn_key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@172.16.42.1 sh -s < /mnt/c/Users/mei/AppData/Local/Temp/opencode/q.sh'
# 断连：Windows 侧清 ARP 后重试
# PowerShell: Remove-NetNeighbor -InterfaceIndex 63 -AddressFamily IPv4 -ErrorAction SilentlyContinue
```

```bash
# 手机只读诊断：
for r in /sys/class/remoteproc/*; do echo "$r name=$(cat $r/name) state=$(cat $r/state) fw=$(cat $r/firmware)"; done
zcat /proc/config.gz | grep -E 'SNS|SMGR|QRTR|QMI|IIO'
lsmod | grep -iE 'sns|smgr|qmi|qrtr|iio'
for d in /sys/bus/iio/devices/iio:device*; do echo "$d $(cat $d/name)"; done
dmesg | grep -iE 'sns|smgr|remoteproc|q6v5'
debugfs -R "ls -l /sensors" /dev/mmcblk1p35
debugfs -R "cat /sensors/sns.reg" /dev/mmcblk1p35 2>/dev/null | sha256sum
```

## 附录 B · 日志里几个“疑似传感器问题”的澄清

| 日志 | 是否与传感器/自动旋转有关 | 说明 |
| --- | --- | --- |
| `qcom_sns_reg … Failed to load fw from: qcom/sensors/sns.reg*` / `probe failed -ENOENT` | **直接相关（唯一缺件）** | 装 `sns.reg-smartisan,osborn`（或 `sns.reg`）即解决（§4 Stage 1） |
| `qcom_q6v5_pas 1a300000.remoteproc: error -22 initializing firmware cdsp.mdt` / `remoteproc2 cdsp offline` | 无关 | CDSP 是计算 DSP；sdm660 的传感器在 ADSP（`remoteproc1`，已 running）。不要为了传感器去修 cdsp |
| `systemd-modules-load: Failed to find module 'crypto_user'` | 无关 | 不影响传感器/旋转 |
| `physmem imem 读失败` | 无关（`docs/99` 已注不影响使用） | 不是传感器问题 |
| `remoteproc0 4080000.remoteproc`（WCN3990）running | 无关（Wi‑Fi/BT 用） | 传感器只依赖 ADSP；QRTR 传输复用同一 `qrtr_smd`/`qrtr` 基础设施（已加载） |
| `qcom,apr 15700000.remoteproc:glink-edge…` | 无关（音频 APR 服务） | 说明 ADSP 的 GLINK 已通；传感器走同一条 GLINK 上的 QRTR |

## 附录 C · 不修改手机前提下的“下一步最小验证”排序

1. 在**主机**验证 sns.reg 提取：`ssh … "debugfs -R 'cat /sensors/sns.reg' /dev/mmcblk1p35 2>/dev/null" > osborn-sns.reg`，大小/哈希对齐（只读，随时可做）。
2. 在**主机**检查守护脚本：`python3 -m py_compile osborn-autorotate`（已做），并可用 mock D-Bus 跑 `--dry-run`。
3. 在**手机**上（需用户/主任务同意并守着 SSH）：Stage 1 在线试 `rmmod qcom_sns_reg && modprobe qcom_sns_reg` → `modprobe qcom_smgr`；把 dmesg 输出带回来，即可确认真实传感器型号与是否需重启。
4. 确认要落盘重启时，按 Stage 1b 先装 4 分钟自动回退 timer，再重启；成功后立即取消 timer 并按 Stage 2–5。