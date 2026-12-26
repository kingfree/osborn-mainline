# 坚果 Pro 2（osborn / SDM660）主线内核整机卡死：根因调研与可执行修复方案

- 调研日期：2026-12-26
- 对象：sdm660-mainline/linux 分支 `sdm660-7.4.0`，本地树 tip `8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0`（2026-12-24），内核 `7.4.0-sdm660`；Arch Linux ARM + Hyprland/Omarchy；rootfs ext4 on `/dev/mmcblk1p49`。
- 方法：读了 `osborn-mainline/docs`、`scripts/`、实际构建树 `osborn/mainline-build/linux` 与 `kernel.config`、实际相机 DTB 反编译和 stock DTB/dmesg；通过 SSH 对手机做了只读现场检查；查证了 sdm660-mainline 的 issue/PR、kernel 源码、Patchwork、上游文档。
- 现场检查结束后（2026-12-26 14:36 UTC）手机 `172.16.42.1` 再次 ping 不通，Windows 侧 UsbNcm 网卡仍为 Up。最后一次成功检查时系统正常（uptime 12 min），期间我只执行了 `dmesg/free/journalctl/cat/mount` 等只读命令；请主会话确认是否又是一次卡死，必要时硬复位。

> 结论先行：**“watchdog: Hard watchdog permanently disabled” 与高通 APSS 硬件看门狗无关**，它是内核 perf-NMI 硬锁死检测器因 cmdline 未开 GICv3 pseudo-NMI 而初始化失败。**当前两次 pacman 卡死，最像是 eMMC 的 CQE + HS400 Enhanced Strobe 路径在重 I/O 下卡死且无法恢复**；第二可能是 **Adreno 512 GPU 挂死导致单核 hard lockup，再通过 seccomp BPF 的 `kick_all_cpus_sync` 让新 SSH 连接卡在登录阶段**；第三是 **sdm660-mainline 7.3+ 社区仍在跟踪的 RCU stall/CPU 不收 IPI 回归**。**“固件保留内存未保留导致重 I/O 锁死”（PR #249）在 osborn 上可以排除**：原厂 DT 的 `removed_regions` 就是 55 MiB，主线 `qhee_code` 也已保留 55 MiB，两边地址区间一致且已实测核对。

---

## 0. 一页结论与行动顺序

| 优先级 | 动作 | 是否要重编内核/DTB | 目的 |
| --- | --- | --- | --- |
| P0 | recovery cmdline 加 `irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10`；再加 `console=ttyGS0,115200`（复用现有 USB ACM / 主机 COM5 抓外部日志） | 只重签 recovery（cmdline 在 `scripts/sign_recovery.py:10`），不用重编内核/DTB | 让硬/软锁死能打印堆栈并自动重启；主机侧拿到卡死前最后日志 |
| P0 | 现在就能写的 sysctl：`panic_on_oops=1`、`hardlockup_panic=1`、`softlockup_panic=1`、`panic_on_rcu_stall=1`、`panic=10` | 否（`hung_task_*` 需重编后才有） | 任何 panic/锁死都转成 10 秒后重启，不再永久躺尸 |
| P0 | `/dev/pmsg0` 心跳 + 主机端 `journalctl -f`/`dmesg -w` 另存；`journalctl --sync`；启用 `systemd-pstore` | 否 | 弥补“日志在 EMMC 上写不进去”和“ramoops 里什么都没有” |
| P0 | 暂缓全盘 `pacman -Qkk`；包分批装；`sync`；先备份 `/etc`、`/home/osborn`、pacman 本地库 | 否 | 降低再次卡死/损坏概率，保底可恢复 |
| P1 | **实验 E1：DTB 去掉 `supports-cqe;`**（保留 HS400ES）重打 recovery，跑同样的 I/O 压力/pacman 验证 | 重编 DTB + 重签 recovery | 直接验证 CQE 假设；若稳定，作为长期配置或继续 E2 |
| P1 | 实验 E2：再去掉 `mmc-hs400-enhanced-strobe`（HS400），必要时降到 HS200 | DTB | 区分 CQE 与 HS400ES 时序问题 |
| P1 | 实验 E3：停掉 Hyprland/quickshell（headless）甚至 DT 禁用 `&adreno_gpu`，跑同样 I/O | 停服务不用；禁用 GPU 要 DTB | 区分 GPU/a5xx 挂死与存储问题 |
| P2 | 重编内核：`CONFIG_HARDLOCKUP_DETECTOR_PREFER_BUDDY=y`（不依赖 pseudo-NMI）、`CONFIG_DETECT_HUNG_TASK=y` + `BOOTPARAM_HUNG_TASK_PANIC=1`、`CONFIG_SOFT_WATCHDOG=m`、`CONFIG_PSTORE_FTRACE=y`、`CONFIG_NETCONSOLE=m/NETCONSOLE_DYNAMIC=y` | 是 | 补上 CQE 挂起时 D 状态任务的检测/panic；buddy 检测器作为 pseudo-NMI 失败时的兜底；可选的 ftrace/netconsole |
| P2 | 硬件看门狗实验：DT 加 `watchdog@17817000 { compatible = "qcom,kpss-wdt"; ... }`，启用 systemd `RuntimeWatchdogSec=15s` | DTB | 一旦可用，即使全 CPU 硬锁死也能硬件复位；**在 sdm660 上未经验证，先单独测试** |
| P3 | 若 E1/E3 都无效：用 7.2.y 稳定分支对照（社区报告 7.2.15 跑 26h 无 stall，7.3.6 有），或加 `cpuidle.off=1` 验证 7.3+ RCU stall 回归 | 换内核/换 cmdline | 排除 7.3+ 回归 |

---

## 1. 现场事实核对（2026-12-26，只读 SSH 检查）

### 1.1 当前启动与配置

| 项目 | 实测值 |
| --- | --- |
| 内核 | `Linux osborn 7.4.0-sdm660 #2 SMP PREEMPT_DYNAMIC Sat Dec 26 14:50:07 CST 2026 aarch64` |
| cmdline | `console=tty0 loglevel=8 ignore_loglevel keep_bootcon panic=-1` 重复两遍 + Android 附加参数 + `nokaslr`；**没有** `irqchip.gicv3_pseudo_nmi=1`、没有 UART console、没有 `ttyGS0` console |
| `/sys/class/tty/console/active` 预期 | 当前只有 tty0（未单独抓，cmdline 决定） |
| CQE / eMMC | `mmc1: CQHCI version 5.10` → `SDHCI controller ... using ADMA 64-bit` → `mmc1: CQE init: success` → `mmc1: Command Queue Engine enabled` → `new HS400 Enhanced strobe MMC card`；`/sys/kernel/debug/mmc1/ios`：clock 200 MHz（实际 192 MHz），8-bit，`timing spec: 10 (mmc HS400 enhanced strobe)`，1.80 V，driver type B |
| ramoops | `ramoops: using 0x400000@0x17a000000, ecc: 0`；`/sys/module/ramoops/parameters`：`record_size=262144`、`console_size=2097152`、`pmsg_size=524288`、`ftrace_size=0`、`max_reason=2`、`mem_type=0`；`/dev/pmsg0` 存在（0220 root:root） |
| pstore 内容 | `/sys/fs/pstore` 为空；`/var/lib/systemd/pstore` 为空；`systemd-pstore.service` **disabled/inactive**；即没有旧记录被归档，真的没有读到任何记录 |
| 看门狗相关 sysctl | `kernel.watchdog=1`、`watchdog_thresh=10`、`kernel.nmi_watchdog=0`、`kernel.softlockup_panic=0`、`kernel.hardlockup_panic=0`、`kernel.panic=-1`、`kernel.panic_on_oops=0`、`kernel.panic_on_rcu_stall=0`；**`hung_task_*` 不存在**（内核未编） |
| 看门狗设备/模块 | 无 `/dev/watchdog*`；`/lib/modules/7.4.0-sdm660/kernel/drivers/watchdog/` 只有 `qcom-wdt.ko.zst`，没有 softdog |
| systemd | `RuntimeWatchdogUSec=0`、`WatchdogDevice=`、`RebootWatchdogUSec=10min` |
| 内存/存储 | 总 3.5 GiB；当前可用约 1.7 GiB；zram0 1.8 GiB zstd，未使用；root ext4 `rw,noatime`；`/var/log/journal` 持久化，242 MiB；quickshell RSS 约 768 MB，Hyprland 约 182 MB |
| GPU 固件 | `msm_dpu c901000.display-controller: [drm:adreno_request_fw [msm]] loaded qcom/a530_pm4.fw / a530_pfp.fw from new location`，`fb0: msmdrmfb`；GPU **没有缺固件** |
| 其他当前 dmesg 错误 | `simple-framebuffer ... framebuffer size ... exceeds memory range`（msm DRM 随后接管，预期噪声）；`spmi spmi-0: cleanup_irq apid=52 ... bad_chained_irq`（见 §4）；`cdsp ... error -22`（未用 cdsp）；`qcom_sns_reg ... sns.reg* failed`（传感器固件缺失，未用） |

### 1.2 两次卡死中的第二次（boot -1）时间线（UTC）

- boot -1：`13:49:16` 开始，`14:04:25` 结束。
- 内核日志最后一条在 `13:49:39`（ASoC 未配置后端 DAI 的提示），之后没有 kernel 消息。
- journal 最后：`14:04:21` session 11 正常关闭 → `14:04:23` 新的 root SSH 公钥登录成功、session 13/14 建立 → `14:04:25` `Started Session 13 of User root` / user manager 启动完成 → **戛然而止**。
- 随后系统失联；重启后 boot 0 从 `14:04:52` 开始。
- 这符合“**SSH 登录触发/紧接着执行 pacman -Qkk 的一瞬间，系统整体冻结或 EMMC I/O 完全终止**”：journald 无法再落盘，所以最后可见记录停在登录阶段；此前 OOM、hung task、ext4 错误都为空，是因为 **hung task 检测未编进内核、RAM 里没有留下 panic**，而不是“内核没有异常”。

### 1.3 原厂 vs 主线保留内存（排除 PR #249 类问题）

- 原厂 `stock0.dts` / stock dmesg（项目文件 `osborn/hw/stock0.dts.txt`、`hw/dmesg_early.txt`）：
  - `removed_regions@85800000`：`reg = <0x0 0x85800000 0x0 0x3700000>`，即 **55 MiB，`0x85800000..0x88efffff`**；stock dmesg 明确 `base 0x85800000, size 55 MiB`。
  - `modem_fw_region@8ac00000` 126 MiB；`adsp_fw_region@92a00000` 30 MiB；`pil_mba_region@94800000` 2 MiB；`cdsp_fw_region@94a00000` 6 MiB；`splash_region@9d400000` 36 MiB；其余为 CMA/共享池。
- 主线 osborn DTS（`&qhee_code { reg = <0x0 0x85800000 0x0 0x3700000>; }`）+ 当前 `/proc/iomem`：
  - `85600000-894fffff : reserved`（覆盖了 55 MiB removed region，并包含主线自己的 rmtfs/smem/tz 子区）。
  - `89500000-8abfffff : System RAM`，**原厂同样把这 29 MiB 当 System RAM**（原厂只保留到 0x88f00000；modem 从 0x8ac00000 开始）。所以 sprout/Lenovo S5 Pro 的“未保留 0x89500000-0x8aafffff 固件内存，重 I/O 时页分配踩进去导致整机 hard lockup”（PR #249）**不适用于 osborn**。算术核对：原厂 dmesg 的 `On node 0 totalpages: 985024` 对应 3,940,096 KiB，恰好比主线可用物理内存 4,166,400 KiB 少 226,304 KiB（221 MiB = 所有 `removed-dma-pool` 节点 55+2+126+30+2+6=221 MiB），说明 0x89500000-0x8abfffff 在原厂同样计入可用内存。
- 注意一个历史警告：12-26 相机 DTB 的启动日志（`osborn/camera-fix/dmesg-run2.txt`）有
  `OF: reserved mem: OVERLAP DETECTED! qhee-code@85800000 (0x85800000--0x88f00000) overlaps with memory@85e00000 (0x85e00000--0x86000000)`，
  因为把继承的 `qhee_code` 从 6 MiB 扩到 55 MiB 后包住了 `rmtfs_mem`（0x85e00000）和 `smem_region`（0x86000000）。这不是内存暴露（整段都在 `reserved` 内），但警告是真的；后面清理 DTS 时应把 rmtfs/smem 作为子区单独处理或确认 `of_reserved_mem_lookup` 仍能命中，不要在没验证前改动它。

### 1.4 ramoops 地址是否安全

- 当前 RAM 范围到 `0x17e4bfff`（`Normal` 区从 `0x100000000` 起）；`ramoops@17a000000` 占 `0x17a000000..0x17a3fffff`（4 MiB），在当前 `/proc/iomem` 里显示：
  - `17a000000-17a3fffff : reserved`（ramoops）
  - `17a400000-17dbfffff : reserved`，`17dc21000...17e4bffff : reserved`（其他内核运行时保留区）
- 即该地址位于可用 RAM 顶端且不与现有保留区冲突；**保持现状即可**，不要为了加 ftrace 另选一个未验证的高地址。当前 `dmesg` 显示 `map non-reusable`（没有 `no-map`），pstore 驱动正常工作。

---

## 2. “watchdog: Hard watchdog permanently disabled” 的来源与看门狗栈

### 2.1 精确定位：内核 lockup detector，不是 APSS 硬件看门狗

在 7.4.0 源码中，该字符串出现在 `kernel/watchdog.c`（不是 `qcom-wdt.c`、不是 `qcom_scm`、不是 genpd）：

```c
// kernel/watchdog.c  (8bd4d00f, 行号见本地树)
static void __init lockup_detector_delay_init(struct work_struct *work)
{
    ret = watchdog_hardlockup_probe();
    if (ret) {
        if (ret == -ENODEV)
            pr_info("NMI not fully supported\n");
        else
            pr_info("Delayed init of the lockup detector failed: %d\n", ret);
        pr_info("Hard watchdog permanently disabled\n");
        return;
    }
    ...
}
```

调用链与失败条件：

1. 配置里有 `CONFIG_HARDLOCKUP_DETECTOR=y` 且 ARM64 没有 ARCH 版本时，默认选的是 **perf 版本**（`CONFIG_HARDLOCKUP_DETECTOR_PERF=y`，`CONFIG_HARDLOCKUP_DETECTOR_BUDDY` 未选）。
2. `kernel/watchdog_perf.c`：`watchdog_hardlockup_probe()` 先看 `arch_perf_nmi_is_available()`，为假就返回 `-ENODEV`。
3. `arch/arm64/kernel/watchdog_hld.c`：`arch_perf_nmi_is_available()` 直接返回 `arm_pmu_irq_is_nmi()`；而 `drivers/perf/arm_pmu.c` 里 `has_nmi` 只有在 PMU 的 `request_nmi()/request_percpu_nmi()` 成功时才为 true。
4. GICv3 的 `IRQCHIP_SUPPORTS_NMI` 只有在 priority masking 启用且 `irqchip.gicv3_pseudo_nmi=1` 时才会由 `gic_enable_nmi_support()` 打开（`drivers/irqchip/irq-gic-v3.c`）。`arch/arm64/Kconfig` 的 `ARM64_PSEUDO_NMI` 帮助文本明确写出要设置这个 early param。
5. osborn 的 cfg **有** `CONFIG_ARM64_PSEUDO_NMI=y`、**有** `CONFIG_HARDLOCKUP_DETECTOR=y`，但 cmdline **没有** `irqchip.gicv3_pseudo_nmi=1` → PMU 的 `request_nmi()` 失败 → `has_nmi=false` → PMUv3 probe 后的 `lockup_detector_retry_init()`（`drivers/perf/arm_pmuv3.c`）再次探测仍返回 `-ENODEV` → 延迟 work 打印上面两行，硬锁死检测永久禁用。随后 `kernel.nmi_watchdog` 读回 0，与现场一致。

> 关键点：这两行 **不是** 说“这颗芯片没有看门狗硬件”，也 **不是** 硬件看门狗被谁关掉；它说的是“perf NMI 硬锁死检测器没有可用 NMI”。

相关源码（固定到本地树 tip 的链接）：

- `https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/watchdog.c#L1341`
- `https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/watchdog_perf.c#L259`
- `https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/arch/arm64/kernel/watchdog_hld.c`
- `https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/irqchip/irq-gic-v3.c`
- `https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/perf/arm_pmuv3.c`（`lockup_detector_retry_init` 调用处）

### 2.2 立即修复（不用重编内核）：加 `irqchip.gicv3_pseudo_nmi=1`

sdm630.dtsi 的 GIC 节点是 `compatible = "arm,gic-v3"`，系统已探测到 `GICv3 CPU interface`；配置和 early param 都满足代码条件。

在 `scripts/sign_recovery.py:10` 的 cmdline 里加：

```
irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10
```

预期启动日志（dmesg）：

```
Pseudo-NMIs enabled using forced ICC_PMR_EL1 synchronisation
```

并且不再出现 `NMI not fully supported` / `Hard watchdog permanently disabled`；验证：

```sh
dmesg | grep -iE 'Pseudo-NMI|NMI not fully|Hard watchdog'
sysctl kernel.nmi_watchdog kernel.hardlockup_panic
# 期望 nmi_watchdog = 1，hardlockup_panic = 1
```

注意：

- 这是“预期可行、需上机验证”的方案：目前没有搜到 sdm660 社区使用 `irqchip.gicv3_pseudo_nmi=1` 的公开记录；GICv3 架构本身支持，但若启动后仍打印 `Hard watchdog permanently disabled`，直接采用下面的 buddy 方案，不要卡在这里。
- `nmi_watchdog=panic` 在 `kernel/watchdog.c` 的 generic `__setup("nmi_watchdog=")` 里解析，会把 `hardlockup_panic` 置 1（官方 kernel-parameters 文档把它标为 X86，但代码是共用的）。若不想用这个参数，启动后用 sysctl 设 `kernel.hardlockup_panic=1` 同样有效。
- 开启后若硬锁死被检测到，会先打印 “Watchdog detected hard LOCKUP on cpu N” + 堆栈，然后因 `hardlockup_panic=1` 进入 panic，再因 `panic=10` 等 10 秒重启。是否能在重启时写入正确 restart reason / 不落进 900E，需要一次受控测试确认（先确认普通 `reboot` 正常，因为 `syscon-reboot-mode@65c` 走的是 restart handler）。

### 2.3 兜底：内核 7.4 自带的“buddy”硬锁死检测器（无需伪 NMI）

7.4 已有 `kernel/watchdog_buddy.c`，原理是每个 CPU 的 softlockup hrtimer 检查“下一个 CPU 的 hrtimer 中断计数是否还在增长”；只要有至少一个 CPU 还能响应定时器中断，就能发现某个 CPU 卡死。Kconfig 里：

```
CONFIG_HARDLOCKUP_DETECTOR=y
CONFIG_HARDLOCKUP_DETECTOR_PREFER_BUDDY=y   # 选了它，PERF 自动关闭，BUDDY 自动开启
# 验证 .config 里应出现：
# CONFIG_HARDLOCKUP_DETECTOR_BUDDY=y
# CONFIG_HARDLOCKUP_DETECTOR_PERF is not set
```

修改方式（本地树有 `scripts/config`）：

```sh
cd <linux-7.4.0-sdm660>
scripts/config --enable HARDLOCKUP_DETECTOR \
  --enable HARDLOCKUP_DETECTOR_PREFER_BUDDY \
  --disable HARDLOCKUP_DETECTOR_PERF
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
grep -E 'HARDLOCKUP_DETECTOR_(BUDDY|PERF|PREFER)' .config
```

buddy 的 `watchdog_hardlockup_probe()` 恒返回 0，不再需要 NMI，所以也不会打印 “Hard watchdog permanently disabled”。社区先例：Xiaomi Wayne (sdm660) 的 Debian 镜像报告启用 buddy 后约 22 秒捕获 hard lockup（见 §4）。限制：如果所有 CPU 都硬锁死/IRQ 全关，它也无法工作；且它只能“发现并 panic”，不能像硬件看门狗那样独立复位。

### 2.4 SDM660 上到底有哪些看门狗

| 机制 | 当前状态 | 能检测/解决什么 | 启用方式 | 局限 |
| --- | --- | --- | --- | --- |
| perf-NMI hardlockup detector | 配置开了但 **未生效**（无 pseudo-NMI） | 单核关中断硬循环/卡死；打印堆栈，可 panic | cmdline `irqchip.gicv3_pseudo_nmi=1`（见 §2.2） | 依赖 GICv3 伪 NMI 在 sdm660 上可用；所有核都死则无效 |
| buddy hardlockup detector | **未编** | 另一核还活着时发现某核不收 hrtimer；打印并 panic | 重编：`HARDLOCKUP_DETECTOR_PREFER_BUDDY=y`（§2.3） | 所有核一起硬挂无效；只能 panic 不能复位 |
| softlockup detector | 已编且运行，但 `softlockup_panic=0` | CPU 在中断开启下长时间不调度（软锁死/中断风暴） | `softlockup_panic=1`，可调 `watchdog_thresh=5` | 硬关中断时不触发；默认只打印 |
| hung task detector | **未编**（`# CONFIG_DETECT_HUNG_TASK is not set`） | 任务在 D 状态超过阈值（例如 CQE I/O 永远不完成）；打印全部栈，可 panic | 重编 `CONFIG_DETECT_HUNG_TASK=y`、`DEFAULT_HUNG_TASK_TIMEOUT=120`、`BOOTPARAM_HUNG_TASK_PANIC=1`，或运行时 sysctl `kernel.hung_task_timeout_secs/hung_task_panic` | 只在系统还能调度 khungtaskd 时工作；适合“内核活着但 I/O 死了” |
| RCU stall 检测 | 已编，`panic_on_rcu_stall=0` | grace period 卡住；打印栈 | sysctl `kernel.panic_on_rcu_stall=1` | 全核冻结时同样无法打印 |
| APSS 硬件看门狗（`qcom-wdt`） | 驱动是 `qcom-wdt.ko.zst`，**sdm630.dtsi 没有 DT 节点**，因此没绑定；无 `/dev/watchdog` | 独立硬件计时器，CPU 全死也能复位 | 见 §2.5 实验性 DT 节点；或下游 `qcom,msm-watchdog`（主线不支持） | **没有人在 sdm660 主线上验证过**；有风险，先隔离测试 |
| softdog（软件看门狗） | **未编**（`# CONFIG_SOFT_WATCHDOG is not set`） | 以定时器软中断喂狗；systemd 或用户态卡死时触发复位 | 重编 `CONFIG_SOFT_WATCHDOG=m`；systemd `RuntimeWatchdogSec=15s`（§6） | 依赖定时器还能跑；全 CPU 关中断硬死时无效，只能算第二层 |
| 长按 Vol Up + Power ~20s | 可用 | 人工冷复位 | 手动 | 会丢未落盘数据，不可自动 |

补充：`arch_timer` 是时钟源/定时器，不是复位看门狗；SDM660 没有 SBSA-GWDT；PM660 的 PMIC/PON 看门狗没有主线驱动；`CONFIG_ARM_SMC_WATCHDOG` 未开且没有已知可用的 SCM watchdog 调用。所以目前唯一可能“全死也能复位”的自动手段就是 APSS `qcom-wdt`（实验）或外部看门狗。

### 2.5 实验性硬件看门狗：给 sdm630.dtsi 加 `watchdog@17817000`

依据：

- 原厂 `stock0.dts` 有 `qcom,wdt@17817000 { compatible = "qcom,msm-watchdog"; reg = <0x17817000 0x1000>; ... qcom,bark-time=<11000>; qcom,pet-time=<10000>; }`。
- 下游 `drivers/soc/qcom/watchdog_v2.c` 的寄存器偏移：`WDT0_RST=0x04`、`BARK_TIME=0x10`、`BITE_TIME=0x14`（与 `qcom-wdt.c` 的 `reg_offset_data_kpss`：RST 0x4 / EN 0x8 / STS 0xC / BARK 0x10 / BITE 0x14 完全对应）。
- 主线 `qcom-wdt` 的 `of_match_table` **没有** `qcom,msm-watchdog`，只有 `qcom,kpss-wdt` 等；所以用 `qcom,kpss-wdt` 绑定。
- `sleep_clk` 在 sdm630.dtsi 是 32764 Hz；`match_data_kpss.max_tick_count = 0xFFFFF` → 最大超时约 32 秒，默认 30 秒；`timeout-sec = <15>` 可行。

在 osborn DTS 末尾加入（**实验性，不要和 E1/E2 混在一起测**）：

```dts
&soc {
    apss_wdt: watchdog@17817000 {
        compatible = "qcom,kpss-wdt";
        reg = <0x0 0x17817000 0x0 0x1000>;
        clocks = <&sleep_clk>;
        timeout-sec = <15>;
    };
};
```

步骤与验收：

1. 重编 DTB + 重签 recovery，刷入后先**不要**设 `RuntimeWatchdogSec`，只看 `dmesg | grep -i wdt`、`ls -l /dev/watchdog*`、`cat /sys/class/watchdog/watchdog0/identity`；确认 probe 成功且没有意外复位/挂死。
2. 用 `modprobe qcom-wdt`（如果自动加载没触发）确认模块绑定。
3. 设 systemd `RuntimeWatchdogSec=15s` 重启；查看 journal 是否报告打开了硬件看门狗；`systemctl show -p RuntimeWatchdogUSec` 应为 15s。
4. 受控验证：在确认普通 reboot 正常的前提下，临时制造一次可控 panic（例如 `echo c > /proc/sysrq-trigger`，需要 `kernel.sysrq=1` 且当前 cmdline 的 `panic=10`），确认会按预期重启而不是卡在 900E。更彻底的看门狗验证：临时加载一个不让系统 ping 狗的场景或停掉 systemd 喂狗（风险自担；不要在日常环境做）。
5. 如果 probe 后系统异常/无输出，立即放弃该节点并刷回；不要把它当既定方案。

---

## 3. 崩溃现场采集：ramoops / pmsg / ftrace / 外部日志 / 网络 / UART

### 3.1 ramoops 已经生效；为什么还是空的

实际 DTB（`osborn/camera-fix/osborn-camera.dts` 与 docs/01 一致）里的节点：

```dts
reserved-memory {
    ...
    ramoops@17a000000 {
        compatible = "ramoops";
        reg = <0x01 0x7a000000 0x00 0x400000>;  /* 0x1_7a000000, 4 MiB */
        record-size  = <0x40000>;              /* 256 KiB per kmsg dump */
        console-size = <0x200000>;             /* 2 MiB console ring */
        pmsg-size    = <0x80000>;              /* 512 KiB userspace messages */
    };
};
```

当前 `CONFIG_PSTORE=y/CONSOLE=y/PMSG=y/RAM=y/COMPRESS=y/DEFAULT_KMSG_BYTES=10240`，`PSTORE_FTRACE` 未开。dmesg 显示：
`ramoops: using 0x400000@0x17a000000, ecc: 0`、`printk: legacy console [ramoops-1] enabled`、`pstore: Registered ramoops as persistent store backend`。

它没留下记录的可能原因：

1. **ramoops dmesg 记录只在 oops/panic 等 kmsg_dump 时写**（`max_reason=2` 只收 PANIC/OOPS，不含普通 reboot/shutdown）。这次没有 panic（硬锁死检测被禁用），所以 `dmesg-ramoops-*` 必然为空。
2. **console 环**（`ramoops-1`）在运行时确实持续写入，但它是内存里的环形缓冲；20 秒长按硬复位可能让 PMIC/SoC 掉电或 DDR 复位，内容就没了；也可能最后一次写损坏了头。历次 `/sys/fs/pstore` 和归档目录都为空，说明现有方式没有拿到它。
3. 没有用户态 pmsg、没有 ftrace、`systemd-pstore` 未运行（虽然它不负责收集，只负责归档，但启用后至少能看到历史记录被保存，而不是留在 pstore 里被下次覆盖）。

**验证 ramoops 是否跨正常 reboot 有效（低风险，先做）**：

```sh
echo "pmsg-test $(date -Is) uptime=$(cut -d. -f1 /proc/uptime)" > /dev/pmsg0
sync
reboot          # 用正常 reboot（会走 restart_reason 0x77665501），不要长按硬复位
```

重启后：

```sh
ls -la /sys/fs/pstore
cat /sys/fs/pstore/pmsg-ramoops-0 2>/dev/null | strings | tail
journalctl -b -1 -u systemd-pstore --no-pager 2>/dev/null | tail
```

如果正常 reboot 后能看到 `pmsg-ramoops-0`，说明 pstore 本身可用，之前是硬复位丢 RAM 或没触发 panic；如果仍然为空，就**不要依赖 pstore 抓硬挂**，以 `console=ttyGS0` / UART 外部日志为准。

### 3.2 建议的 ramoops DTB 配置（给 ftrace 留空间）

保持同一地址和 4 MiB 总大小，加入 ftrace（需要重编内核开 `CONFIG_PSTORE_FTRACE=y`）：

```dts
ramoops@17a000000 {
    compatible = "ramoops";
    reg = <0x01 0x7a000000 0x00 0x400000>;
    record-size  = <0x40000>;   /* 256 KiB：dmesg/oops 记录 */
    console-size = <0x200000>;  /* 2 MiB：console 环 */
    pmsg-size    = <0x80000>;   /* 512 KiB：/dev/pmsg0 */
    ftrace-size  = <0x40000>;   /* 256 KiB：pstore ftrace 环 */
    max-reason   = <2>;         /* OOPS + PANIC；要抓普通 shutdown 可设更大 */
};
```

总占用 2 + 0.5 + 0.25 = 2.75 MiB，剩余 1.25 MiB 给 `record-size` 记录（256 KiB 的整数倍；实际可用条数由驱动按头部开销算出）。不要同时用 cmdline `ramoops.mem_address=...`（DT 在时模块参数不会覆盖 DT 解析；要用 cmdline 就必须同时保证内存已被 `reserved-memory` 或 `mem=` 保留）。可选 cmdline（仅备忘，不推荐与 DT 混用）：
`ramoops.mem_address=0x17a000000 ramoops.mem_size=0x400000 ramoops.record_size=0x40000 ramoops.console_size=0x200000 ramoops.pmsg_size=0x80000`。

Kconfig 对应：`CONFIG_PSTORE=y`、`CONFIG_PSTORE_RAM=y`、`CONFIG_PSTORE_CONSOLE=y`、`CONFIG_PSTORE_PMSG=y`、`CONFIG_PSTORE_FTRACE=y`、`CONFIG_FUNCTION_TRACER=y`、`CONFIG_DEBUG_FS=y`。`PSTORE_DEFAULT_KMSG_BYTES` 对 ramoops 的 dmesg 记录不生效（ramoops 用自己的 record 大小），可保持 10240。

参考：
- 绑定文档：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/Documentation/devicetree/bindings/reserved-memory/ramoops.yaml
- 说明文档：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/Documentation/admin-guide/ramoops.rst
- sdm660 实例：clover PR #47（`ramoops@9fe00000`，1 MiB，console 0x80000/ftrace 0x1000/record 0x1000/pmsg 0x8000）：https://github.com/sdm660-mainline/linux/pull/47

### 3.3 pmsg 心跳（无需重编，立即可用）

`/dev/pmsg0` 每次 `write()` 追加一条用户态消息；下次启动 pstore 会导出为 `/sys/fs/pstore/pmsg-ramoops-0`（没开 systemd-pstore 时）。写个小脚本：

```sh
# /usr/local/sbin/pmsg-heartbeat.sh
#!/bin/sh
while :; do
    printf 'HB %s up=%s load=%s dirty_kB=%s\n' \
        "$(date +%s)" "$(cut -d. -f1 /proc/uptime)" \
        "$(cut -d' ' -f1-3 /proc/loadavg)" \
        "$(awk '/^Dirty:/{print $2}' /proc/meminfo)" > /dev/pmsg0
    sleep 5
done
```

```ini
# /etc/systemd/system/pmsg-heartbeat.service
[Unit]
Description=pstore pmsg heartbeat
After=local-fs.target

[Service]
Type=simple
ExecStart=/usr/local/sbin/pmsg-heartbeat.sh
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
```

```sh
chmod +x /usr/local/sbin/pmsg-heartbeat.sh
systemctl daemon-reload
systemctl enable --now pmsg-heartbeat.service
```

读法：启动后 `strings /sys/fs/pstore/pmsg-ramoops-0 | tail -n 40`，最后一条 `HB <epoch>` 的时间戳能告诉你系统死在哪个时间点；可在跑风险命令（pacman 等）前额外手写 `echo "STAGE before-pacman" > /dev/pmsg0`。512 KiB 环按每 5 秒约 60–80 B 可存 9 小时以上，环形覆盖旧的，无需清理。**注意**：如果硬复位真的清掉 DDR，pmsg 也会一起丢；它不能替代主机侧日志。

### 3.4 ftrace 持久化（只适合定向短时抓）

开了 `CONFIG_PSTORE_FTRACE=y` 且 DTB 有 `ftrace-size` 后：

```sh
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
echo 0 > /sys/kernel/debug/tracing/tracing_on
# 可选：只跟可疑子系统，降低开销
echo 'mmc_*' > /sys/kernel/debug/tracing/set_ftrace_filter   # 例：文件名按实际函数名调整，先查 available_filter_functions
echo function > /sys/kernel/debug/tracing/current_tracer
echo 1 > /sys/kernel/debug/tracing/tracing_on
echo 1 > /sys/kernel/debug/pstore/record_ftrace
# ... 只在这个窗口内复现/压测（建议 <= 60 秒） ...
echo 0 > /sys/kernel/debug/pstore/record_ftrace
echo 0 > /sys/kernel/debug/tracing/tracing_on
```

下次启动读 `ftrace-ramoops`（地址用 `System.map` 或 `scripts/decode_stacktrace.sh` 解析；无 KASLR 的话地址直接可查）。它会记录**每一次**函数调用到持久 RAM，全局开启开销很大，不要 24/7 开；只作为“已经缩小到某个子系统”后的最后一击。

### 3.5 panic 现场信息（7.4 的语法）

- 7.4 中 `panic_print=` 已废弃（`kernel/panic.c:87` 会提示）。新参数是 `panic_sys_info=`，可写逗号列表：`tasks,mem,timers,locks,ftrace,all_bt,blocked_tasks`（见 `lib/sys_info.c`）；需要回放整个 console ring 时用 `panic_console_replay`。较短的选择例如 `panic_sys_info=tasks,blocked_tasks`；pstore 的 dmesg record 只有 256 KiB，`all_bt` 这种大输出可能把有用信息挤掉，console 2 MiB 环还能兜底。
- 相关 sysctl：`kernel.panic_on_oops=1`、`kernel.panic_on_rcu_stall=1`、`kernel.softlockup_panic=1`、`kernel.hardlockup_panic=1`、`kernel.hung_task_timeout_secs=120`、`kernel.hung_task_panic=1`、`kernel.hung_task_all_cpu_backtrace=1`、`kernel.panic=10`。
- **关于当前的 `panic=-1`**：kernel-parameters 文档明确：`panic=<0` 表示**立即重启**，`0` 才是永远等待，`>0` 是延迟 N 秒。所以现在的 `panic=-1` 不是“不要重启”，而是“一 panic 就立即 emergency_restart”。建议显式改成 `panic=10`，让 console/pstore/延迟日志有时间落完，并避免不确定的立刻 PSCI 复位路径。

### 3.6 首选外部日志：复用 USB ACM 的 `console=ttyGS0,115200`（P0）

现场检查确认当前内核配置 **`CONFIG_U_SERIAL_CONSOLE=y`**，并且持久 initramfs 在启动早期就绑定 `acm.GS0`（`setup_gadget`），主机侧 COM5 就是手机的 `ttyGS0`。`drivers/usb/gadget/function/u_serial.c` 的 `gserial_alloc_line()` 会对 port 0 调用 `gs_console_init()`，注册名为 `ttyGS`、index 0 的 console（`CON_PRINTBUFFER`，注册时回放已有 kmsg 环形缓冲）。

因此只需在 cmdline 里加：

```
console=ttyGS0,115200
```

预期效果：

- 主机打开 COM5（115200 8N1，PuTTY/minicom/plink，保存日志到文件）即可在 initramfs 绑定 gadget 后看到内核日志（包括被缓冲的早期启动日志，具体回放量取决于环形缓冲大小）。
- 手机侧验证：`cat /sys/class/tty/console/active` 应同时包含 `tty0` 和 `ttyGS0`；`dmesg | grep -i 'ttyGS\|console' | tail`。
- **卡死时它不依赖手机往 EMMC 写任何东西**；最后一行会留在主机 COM5 日志里。即使硬挂导致后续无输出，也能看到最后一条打印；配合 panic/看门狗触发时还能看到 panic 全文。
- 注意：`ttyGS0` 同时可能被 `serial-getty@ttyGS0` / initramfs getty 占用；主机打开 COM5 抓日志时不要期待同时交互登录；抓日志优先。gadget 绑定前（最早几百毫秒）的日志看不到，这部分由 `pstore` 或硬件 UART 兜底。

### 3.7 其他采集通道

**A. 硬件 UART（真实 1.8V 串口）**

- osborn DTS 已把 `&blsp1_uart2`（`serial@c170000`，`qcom,msm-uartdm-v1.4`）设为 okay，`stdout-path = "serial0:115200n8"`；pinctrl `blsp1_uart2_default` 使用 **TLMM GPIO4 / GPIO5**，function `blsp_uart2`（stock DTS 也确认 `uart_console_active` 用这两个 pin）。
- 当前内核已编 `CONFIG_SERIAL_MSM=y`、`CONFIG_SERIAL_MSM_CONSOLE=y`；在 cmdline 加：
  ```
  console=ttyMSM0,115200n8 earlycon=msm_serial_dm,0xc170000
  ```
  `earlycon=msm_serial_dm,0xc170000` 是 stock cmdline 用过的形式（`msm_serial.c` 的 `OF_EARLYCON_DECLARE(msm_serial_dm, "qcom,msm-uartdm", ...)`），可从内核最早阶段出字。
- **没有检索到 Nut Pro 2 公开的 UART 测试点位置/拆解资料**；需要拆机（玻璃后盖/卡扣，有损坏风险）在主板找测试点，用万用表确认 GND，再找开机时有 115200 波形的 TX/RX。GPIO4/5 的焊盘不一定引出到可焊点，需自行跟线。**UART IO 是 1.8V**，必须用 1.8V 电平的 USB-UART（FT232H 1.8V VCCIO/CP2102+电平转换），绝不能直接接 3.3V/5V。风险高、门槛高，优先级低于 `console=ttyGS0`；但它是唯一能在 gadget/DRM 都挂掉后仍出日志的通道。

**B. netconsole / netpoll**

- 当前 `# CONFIG_NETCONSOLE is not set`，也没有 netpoll。
- **不要走 `usb0`（NCM gadget）**：`u_ether.c / f_ncm.c` 没有 NAPI 和 `ndo_poll_controller`，netpoll 的 `poll_napi(dev)` 轮询不到接收路径，目标不可用。
- `wlan0` 的 `ath10k_snoc` 有 NAPI（`netif_napi_add`），理论上可作 netconsole 目标；但依赖 WiFi 固件/射频/关联都还活着，实际只在“内核 oops/panic 但 WiFi 没挂”时有意义，而且日志仍要先经过 WiFi 队列。优先级低，可作为补充：
  - 内核：`CONFIG_NETCONSOLE=m`、`CONFIG_NETCONSOLE_DYNAMIC=y`（`NETPOLL` 由 NETCONSOLE def_bool 自动带出）；`modprobe netconsole`。
  - configfs：
    ```sh
    mkdir -p /sys/kernel/config/netconsole/target1
    cd /sys/kernel/config/netconsole/target1
    echo wlan0 > dev_name
    echo <手机wlan0的IP> > local_ip
    echo <主机wlan0的IP> > remote_ip
    echo 6665 > local_port
    echo 6666 > remote_port
    echo <主机wlan0的MAC> > remote_mac
    echo 1 > enabled
    ```
  - 主机（Linux/WSL 或 ncat）：`nc -u -l -p 6666 | tee netconsole.log`；先 `iw dev wlan0 set power_save off`。
  - 文档：https://docs.kernel.org/networking/netconsole.html

**C. systemd-pstore / 归档**

`systemd-pstore.service` 现在 disabled，所以不会把 pstore 记录搬去归档。启用它可避免记录留在 `/sys/fs/pstore` 里被下次启动覆盖/清空：

```sh
systemctl enable --now systemd-pstore.service
# 之后看归档：
journalctl -u systemd-pstore -b --no-pager
find /var/lib/systemd/pstore -type f | tail
```

注意：启用后 `/sys/fs/pstore` 会被清空（文件被移走），看归档目录即可。文档：https://www.freedesktop.org/software/systemd/man/latest/systemd-pstore.service.html

**D. kdump / kexec**

当前 `CONFIG_KEXEC=y`、`CONFIG_CRASH_DUMP=y`、`CONFIG_PROC_VMCORE=y`，但 `KEXEC_FILE` 未开，没有 `crashkernel=` 预留，也没有 kexec-tools 配置；在无 UEFI/ACPI、Android 分区的 osborn 上做 kdump 需要单独预留内存、加载第二内核和 DTB，复杂且尚未验证。优先级低：先用 pstore + 外部 console + panic 重启，不要一开始就折腾 kdump。

**E. Magic SysRq**

`CONFIG_MAGIC_SYSRQ=y`；`/proc/sysrq-trigger` 支持 `t`（全部任务栈）、`w`（D 状态任务）、`l`（所有 CPU 栈）、`c`（crash/panic）、`b`（重启）、`s`（sync）。只能在用户态还能写 proc 时用（例如卡死前由脚本/定时器触发），对瞬间硬挂无助。可通过 SSH 在**风险操作前**确认 `echo w > /proc/sysrq-trigger` 可用。

---

## 4. SDM660 / MSM8998 / SDM845 平台已知整机挂死根因与 2024–2026 最新动态

以下条目均给出原始链接；“相关性”均针对 osborn 当前故障。

### 4.1 sdm660-mainline 里的关键 issue / PR

| 来源 | 内容 | 与 osborn 关系 |
| --- | --- | --- |
| **Issue #96（open）** “Kernel deadlock/hang/stall” https://github.com/sdm660-mainline/linux/issues/96 | 6.15/6.16/6.17 上 GPU fault → `adreno_idle timeout waiting to drain ringbuffer` / `a5xx_irq gpu fault` / `hangcheck recover!` → RCU stall → `Watchdog detected hard LOCKUP`。禁用 DRM 节点（`SUBSYSTEM=="drm", RUN+="/usr/bin/rm -f %N"`）对部分人“有些帮助”。2026-01-09 报告：**“Heavy disk access also appears to cause stalls.”** 2026-10-03 setotau 拿到了 a512 挂死的 command stream，但尚无修 | **高**：GPU 挂死→硬锁死→SSH 卡死的完整机制有公开记录；重 I/O 也会触发/复现 stall。 |
| **Issue #33（open）CPR 串下 2026-12 讨论** https://github.com/sdm660-mainline/linux/issues/33 | minlexx：**自 7.3.y 起（7.4-rc 仍在）某些设备出现 RCU stall，7.2 没有**（lavender 有，pioneer/whyred/jasmine/clover 没有），与 cpufreq/CPR 无关。lmn451 在 jasmine 7.3.6（cpufreq 关闭）上观察到：`CPU6's local timer and IPI counters stopped advancing` → hard lockup → RCU stall；同机 7.2.15 关闭 scaling 跑 26h39m 无 stall，开 CPRh+schedutil 10h 无 stall | **中**：7.4.0 可能带着未定位的 7.3+ 回归；尚不能解释“恰好 pacman 重 I/O”，但若 E1/E3 排除后仍挂，必须做 7.2.y 对照。 |
| **PR #240（merged 2026-11-14）** “Drop idle states that are never entered” https://github.com/sdm660-mainline/linux/pull/240 | payton 上 5 个 idle state 有 4 个从未进入：cluster 状态 PSCI 参数不对，CPU retention 误置 power-down 位；修复后错误 idle 进入从 ~133k/s 降到 ~9/s，消除了 s2idle 下假的 “Watchdog detected hard LOCKUP”，待机电流 277→115 mA。**该修复已在 7.4.0 的 sdm630.dtsi 中（当前手机只有 3 个 state：WFI、cpu-sleep-0-0、cpu-sleep-0-1）** | 解释并修复了旧版一类误报/功耗问题；不能解释 #33 里 7.3+ 的新 stall。 |
| **PR #249（closed/merged，sprout）** https://github.com/sdm660-mainline/linux/pull/249 | Lenovo S5 Pro 原厂 `removed_regions` 为 0x5300000（到 0x8ab00000），主线只保留到 0x89500000，剩余 0x89500000–0x8aafffff 被当 System RAM。重 I/O（解大容器镜像/拷贝）时页缓存增长分配到该区 → **hard LOCKUP / RCU stall on varying CPUs / 故障 CPU 不响应 IPI（连 pseudo-NMI 都不回）** → panic/看门狗复位。修复即加回保留区 | **已排除**：见 §1.3，osborn 原厂就是 55 MiB 且主线已保留 55 MiB；`0x89500000-0x8abfffff` 原厂也是 System RAM。此条提醒：换其他 sdm660 设备要核对 stock `removed_regions` 大小；也给“内存保留区被分配器踩到”的典型症状提供对照。 |
| **#226 / PR #238 / PR #252（merged 2026-10-30 / 11-01）** GPU 修复汇总 https://github.com/sdm660-mainline/linux/issues/226 , https://github.com/sdm660-mainline/linux/pull/238 , https://github.com/sdm660-mainline/linux/pull/252 | 2026-09/10 合集：a5xx 不再访问 GPMU 寄存器（避免 GPU crash 后做 coredump 时二次挂死/锁死，来自 `20260920-a5xx-no-gpmu-v1` 等）、adreno progress、CP_RB_WPTR 加锁、GPU MMU faults 修复（#145/#201）。2026-10-30 评论称“都 pick 了”，剩 WIP WPTR 在 10-31 发到 list | **已包含在 7.4.0 树**（合并早于 12-24 tip）；能减少 GPU 崩后的二次 hang，但 #96 的 a512 主挂死尚无最终修复。 |
| **Issue #244** https://github.com/sdm660-mainline/linux/issues/244 | platina A512 的 Mesa Freedreno 渲染花屏/缺字/掉帧；minlexx 让去 mesa issue #8442；fakio 给 mesa MR 45465 | 说明 a5xx 用户态/内核仍有大量未稳定点；与“偶发挂死”可相关但非直接证据。 |
| **PR #59（merged 2025-03-14）** https://github.com/sdm660-mainline/linux/pull/59 | lavender/clover 的 SD/eMMC DT 修复：补 `vmmc/vqmmc` 供电，clover 打开 `supports-cqe` + `mmc-hs400-enhanced-strobe`；修 SD 检测脚等 | 说明 **CQE + HS400ES 是 sdm660 主线设备的常规配置**，不是 osborn 独有错误配置；osborn 的 `vmmc/vqmmc` 已正确。 |
| **PR #236（merged 2026-10-08）** https://github.com/sdm660-mainline/linux/pull/236 | PM660 充电器 SMBx 的看门狗 bark handler 写错寄存器（写 0x643 而非 0x1643）；Moto X4 在 fastboot 停留后 bootloader 武装的充电器看门狗会 bark，驱动接管时把 CPU 锁死。修复后 6/6 不再挂 | **不是当前故障**（不是 fastboot 后启动时挂），但说明 PM660 上确有“看门狗/充电器”类挂死；7.4.0 已含。 |
| **PR #274（merged 2026-12-08）** “SDM630: Restart the ADSP after a stop” https://github.com/sdm660-mainline/linux/pull/274 | ADSP 在 sdm630 上每 boot 只能启动一次，stop/crash 后再启动 -110；原因是 boot 期间没投 ADSP proxy rail（PM660L LDO9 / RPMPD_SSCCX）。修后可在 crash 后重启 ADSP | 7.4.0 已含（按合并时间）；osborn 当前 ADSP 正常启动用于音频；cdsp -22 是未用 cdsp，不是本故障。 |
| **PR #270（open）** CAMSS SDM660 fixes https://github.com/sdm660-mainline/linux/pull/270 | TOP GDSC、ISPIF reset、CSIPHY 269.333 MHz、CSID 映射、vdda/vdd_sec 真稳压器；**尚未合并**，osborn 只打了 NULL 判空补丁 | 相机推流后异常/热重启卡死的历史问题仍存在；在 PR #270 等修复落地前别推流。与本次 pacman 卡死无关。 |
| **Issue #199 / #243** https://github.com/sdm660-mainline/linux/issues/199 ，https://github.com/sdm660-mainline/linux/issues/243 | whyred 4GB + IPA2-lite 拨号时 modem crash loop（zram 挤占 CMA 触发 BAM assert；uC SMMU 未支持）；WCN3990 AP 断连后认证超时 | 本项目不用 IPA/移动数据，zram 仅 1.8G 且未用；WiFi 固件修复（docs/04）已做，扫描不再崩。低相关。 |
| **PR #228（merged 2026-10-07）** https://github.com/sdm660-mainline/linux/pull/228 | sdm660 USB suspend 修复；不影响当前不 suspend 的场景 | USB NCM 掉线是卡死的结果而非原因；不需要为此改 USB。 |
| **Issue #2（xiaomi-wayne-debian-sdm660）** https://github.com/jakecommon/xiaomi-wayne-debian-sdm660/issues/2 | 7.0.9 上 initramfs 未带 a530_pm4/pfp 固件 → 首次延迟加载/读 GPU debugfs 时触发 `watchdog: CPU3: Watchdog detected hard LOCKUP on cpu 4` → RCU stall → CPU4 不响应 IPI → **新 SSH 连接在 `sshd-auth` 做 seccomp BPF JIT 时调用 `kick_all_cpus_sync()` 等所有 CPU 同步指令缓存而永久卡住**（ICMP 可通、SSH 无 banner）。修复：固件打进 initramfs；sysctl 开 `hardlockup_panic/softlockup_panic/panic_on_oops` + `panic=5`；headless 可 DT 禁用 `gpu@5000000` | **机制高度相关**：osborn 的 GPU 固件已正常加载（不是缺固件），但“单核被 GPU/驱动硬锁 → 新 SSH 卡死、ping 可能还通”的链条完全可复现同样现象；也解释了为什么“TCP 能连但不返回 banner”。 |
| **PR #7（GlassineOS/linux）** https://github.com/GlassineOS/linux/pull/7 | kexec 新内核继承旧内核留下的 SPMI PMIC 中断使能，若 APID 不在当前范围，`pmic_arb_chained_irq` 反复 `handle_bad_irq()` → ~212k IRQ/s → CPU0 soft lockup/panic；init 时清掉自己 EE 的使能 | **不适用**：这是 kexec 继承中断使能的特例；本项目由 ABL 直接启动。当前 dmesg 只有一次 `cleanup_irq apid=52` + `bad_chained_irq`，没有中断风暴计数增长；不要把它当成本次根因（可作为低优先级清理项观察）。 |

### 4.2 eMMC / SDHCI / CQE / HS400 主线进展（2024–2026-12）

- **HS400 过渡时钟翻倍修复**：commit `b1f856b1727c` “mmc: sdhci-msm: Avoid early clock doubling during HS400 transition”（2025-11，稳定标记）——HS400 切换途中不得 >52MHz，旧代码提前翻倍到 104MHz 可能 CRC/CMD timeout。已包含在 7.4.0 的 `sdhci-msm.c` 中（本地源码已是新逻辑）：https://github.com/torvalds/linux/commit/b1f856b1727c2eaa4be2c6d7cd7a8ed052bbeb87
- **CQHCI 修复**：`aea62c744a9a` “mmc: cqhci: Fix checking of CQHCI_HALT state”（2024-08，stable）；`0aae2c731758` “mmc: cqhci: fix to missed endian conversions”（2026-06）。均在 7.4.0。
- **尚未合并的 CQE 恢复补丁（截至 2026-12-24 tip）**：
  - **v5 系列（2026-12-24，Chromium，Athira Palliprath）**：`mmc: cqhci: Log error IRQ details and card R1 status on recovery`、`mmc: block: Reset card before final CQE recovery retry` 等 4 个。问题：CQE 错误重试 `MMC_CQE_RETRIES` 次后直接 IOERR，只要 CMD48 成功就**从不 `mmc_hw_reset()`**；修复是在最后一次重试前 reset（并排除 DCMD/flush 以免丢写缓存），同时补错误 IRQ 的 CRI/CRA 日志。状态：patchwork “new”，**未进 7.4.0**。链接：https://patchwork.kernel.org/project/linux-mmc/patch/20261224-cqe-recovery-fix-v5-4-ff13d46fb4b3@chromium.org/
  - **“Enable force hw reset during cqe recovery”**（Qualcomm，2022/2025 重发）：给 `sdhci-msm` 设 `mmc->cqe_recovery_reset_always = true`，CQE recovery 总是走硬件 reset。状态 new，未合并；7.4.0 的 `sdhci-msm` 也没有 `cqe_recovery_start` 的硬复位路径。链接：https://patchwork.kernel.org/project/linux-mmc/patch/20250514111155.10896-3-quic_sartgarg@quicinc.com/
  - “mmc: cqhci: keep CQE enabled if halt times out”（RFC，2026-06-23）：halt 超时后不要继续 disable CQE，避免状态更乱；未合并。链接：https://patchwork.kernel.org/project/linux-mmc/patch/20260623140401.80963-1-pengpeng@iscas.ac.cn/
  - “mmc: cqhci: Add panic-context CQE off”（2026-12 系列，Broadcom/Chromium）：panic 上下文里做 CQE off 以利于 kexec/panic；未合并，且本项目无 kdump，优先级低。
  - “mmc: sdhci-msm: Add quirk to disable CQE for ICE legacy mode”（2025-12-24）：仅针对带 ICE 且非 CQE 卡的旧模式，**不适用**于 osborn（不加密、无 ICE 使用）。链接：https://patchwork.kernel.org/project/linux-mmc/patch/20251224101050.3497746-1-quic_mdalam@quicinc.com/
- **CQE 恢复失败的后果**：若 CQE 任务超时/控制器进入异常，CQE recovery 可能停在 halt/清任务循环里，或重试耗尽仍不 reset 卡；`sdhci-msm` 的内核线程/工作队列一直等 I/O，所有读写 eMMC 的用户态（sshd 读库、journald 落盘、pacman）卡在 D 状态。此时：网络软中断可能仍工作（ping 通）、新 SSH 连接能完成 TCP 握手但 sshd 读文件/启动用户态失败（无 banner）；如果 CQE 中断风暴或 IRQ 被长期占用，则进一步发展为整机硬挂。**这与本次两次事件的表现高度一致**。
- **HS400 Enhanced Strobe**：许多 sdm660 设备都用（见 PR #59 与各 DTS），不是“必然有 bug”；但它对时序/供电/tuning 更敏感，且与 CQE 叠加时错误路径会进入上述 recovery。因此需要 E1/E2 分离变量。
- **`sdhci-caps-mask`**：`drivers/mmc/host/sdhci.c` 支持从 DT 屏蔽 SDHCI caps 位；`SDHCI_CAN_64BIT = 0x10000000`。可写 `sdhci-caps-mask = <0x10000000 0x0>;` 屏蔽 64-bit DMA，但 sdm660 上没有已知必须这么做的证据（OmaMobile PR #370 是 SM8250 的 Samsung r8q 特例：没有 SMMU 时 64 位 ADMA 描述符跑到 4 GiB 以上导致 ADMA Err；osborn 不是该场景）。只在 E1/E2 都无效且日志指向 ADMA/64-bit 时再试。

### 4.3 其他子系统（GPU / DRM / DSI / genpd / interconnect / cpuidle / ADSP / WiFi / USB）

| 子系统 | 已知情况（2024–2026） | 对 osborn 的判断 |
| --- | --- | --- |
| **freedreno a5xx / Adreno 512** | #96 的 GPU fault/hangcheck/hard lockup 仍未解；a512 zap 固件 + `gpio-shared-proxy` 已让 GPU 可用；#226 合集修复了崩溃后的二次 hang、MMU fault、WPTR 锁等；A512 具体挂死命令流已抓到但未修 | **第二嫌疑**；与重 I/O 的关联可能通过内存压力/quickshell 768MB/GPU shrinker 间接发生；需要 E3 headless/禁用 GPU 验证 |
| **msm DRM / DSI / TD4310** | 未见 TD4310/osborn 特有“整机硬挂”issue；PR #293 只是新增 Shenchao 面板变体，PR #153 是 whyred/pioneer 触控 probe 延迟，PR #124 是 unprepare 时发 DSI 命令；#96 日志里有 DSI atomic commit “Resource busy”，但伴随 GPU 挂死 | 当前两次事件不指向 DSI；若停 Hyprland 后仍挂，可排除 |
| **rpmh/genpd/rpmpd** | sdm660 用 RPM + rpmpd（不是 RPMh）；PR #274 修 ADSP proxy rail；PR #240 修 idle state；未见 rpmpd 掉电导致重 I/O 挂死的 open issue | 低；若根因是 GPU/ADSP 电源域，归入对应子系统 |
| **interconnect / bimc** | sdhci 有 `sdhc-ddr`、`cpu-sdhc` interconnect；dmesg 偶见 `sync_state() pending`；未见 sdm660 因 interconnect 导致 I/O 卡死的 issue | 低；E1 若证明是 eMMC 路径，才考虑 ICC 投票/频率 |
| **cpufreq / cpuidle / PSCI** | 7.4.0 已修 idle state（#240）；#33 报告 7.3+ RCU stall，CPU 本地 timer+IPI 停止，**在 cpufreq 关闭时也发生**；lmn451 7.2.15 26h 稳定，7.3.6 6h50m 挂；minlexx 多设备见 7.3.y/7.4-rc stall 而 7.2 无 | **第三嫌疑**；做 7.2.y 对照 / `cpuidle.off=1`；项目本身配置 `ARM_QCOM_CPUFREQ_HW=m`、`QCOM_CPR=m`，未见已加载的 cpufreq 调频（主要是 boot clock） |
| **ADSP / remoteproc** | PR #274 使 ADSP stop/crash 后可重启；osborn ADSP 对音频正常；cdsp -22 不用 | 低；headless 测试时若不用 UCM/PipeWire，ADSP 甚至不会成为活跃负载 |
| **WCN3990 / ath10k_snoc** | docs/04 已用原厂 board-2 + 改 firmware-5 特性位修掉扫描崩溃/soft lockup；issue #199 是 modem+IPA2 崩溃，issue #243 是 AP 断连后认证超时；无“重 I/O 整机锁死”证据 | 低；做一次关 WiFi 对照即可；注意若真挂到 modem 子系统，可能连带掉 WiFi/BT，但那是结果 |
| **USB gadget (NCM/ACM)** | PR #228 修 suspend；不涉及本场景；NCM 掉线/“No route to host”是失联后的表现（或 NCM 端点被卡死的 CPU 拖住） | 低；反而应利用 ACM `ttyGS0` 做 console 观测 |
| **LLCC / SMMU** | 未见 sdm660 重 I/O 挂死直接指向 LLCC；PR #292（open，payton）是 SMMU/GPU 修复汇总 | 低；若 E3 显示 GPU fault 且日志有 SMMU fault，再查 #292 |
| **camera CAMSS** | PR #270 仍未合并；本地只做了 NULL 判空；VFE 无 SOF；推流异常/热重启后可能卡死（docs/07） | 与本次无关；但刷相机 DTB 后如果再次出现“相机后挂死”，按老问题处理，别连续推流 |
| **PMIC/充电器看门狗** | PR #236 修 SMBx 看门狗写错寄存器导致 fastboot 后 boot 挂死；已含 7.4.0 | 与本次无关；但说明“看门狗 bark 路径写错寄存器”在 PM660 上确有前科 |

---

## 5. 针对本项目的最可能原因排序与验证实验

### 5.1 排序（针对 2026-12-26 两次 pacman 场景）

| 排名 | 假设 | 估计可能性 | 支持证据 | 反驳/不确定性 | 一票验证 |
| --- | --- | --- | --- | --- | --- |
| **1** | **eMMC CQE + HS400ES 路径在重 I/O 下卡死，且 CQE recovery 无法恢复** | 高（~50–60%） | 两次都恰好发生在重 I/O（装 ~60 包解 papers；全盘 `pacman -Qkk` 校验）；日志/落盘突然停止，ext4 需 journal 恢复、0 字节文件、pacman DB 半截；当前 CQE+HS400ES 开启；主线 CQE recovery 确有已知缺陷（v5 未合并）；hung_task 未编 → 内核即便活着也只能无限等 I/O，表现为 SSH 能连不返回 banner / NCM 掉 | CQE+HS400ES 是多个 sdm660 设备常规配置，无 sdm660 专项 bug 报告；pstore 没留下 `cqhci timeout` 日志（但 pstore 已证实为空，不能反证） | **E1：去 `supports-cqe` 后同样压力** |
| **2** | **Adreno 512 挂死引发单核 hard lockup；新 SSH 在 seccomp BPF 阶段卡死** | 中高（~20–30%） | #96 有完整 GPU fault→hard lockup→RCU stall 记录，且明确提到“heavy disk access also appears to cause stalls”；quickshell 768MB + Hyprland 活跃；重 I/O 填充 page cache → 内存回收/GPU shrinker 压力；wayne #2 证明单核 hard lockup 会让新 SSH 卡在 no banner；硬锁死检测当前被禁用 | 失败与 pacman 时间强相关，不似随机 GPU 负载；没有抓到 `gpu fault/hangcheck` 日志；A512 挂死通常有 GPU 日志（但若日志写不进 eMMC/硬重置丢 pstore 就看不到） | **E3：headless/禁用 GPU 后同样压力** |
| **3** | **7.3+/7.4 的 RCU stall / CPU 不收本地 timer 与 IPI 回归** | 中低（~10%） | #33 明确：7.3.y/7.4-rc 某些 sdm660 设备出现，7.2.15 稳定 26h；CPU 本地 timer+IPI 停止；不依赖 cpufreq | 未必与重 I/O 相关；受影响设备分布不均；osborn 是否命中未知 | **E5：`cpuidle.off=1`/7.2.y 对照 + buddy 日志** |
| **4** | 其他外设/内核子系统（WiFi/ADSP/DSI/USB/电源域/genpd） | 低（~5%） | USB 掉线、偶发“No route to host” | 无具体报错指向；海量测试与日常使用大多正常；WiFi 扫描问题已修 | E6：逐项关闭对照；E0 日志确认 |
| **5** | 内存保留区被内核分配器踩到（#249 类） | 很低（<2%） | 症状相似（重 I/O → hard lockup，无日志） | **osborn 原厂/主线保留区已核对一致**；`0x89500000-0x8abfffff` 两边都是 System RAM；当前 /proc/iomem 正常 | 已完成核对；仅保留为“DTS 大改后复查项” |
| **6** | eMMC 硬件老化/供电/DDR/PMIC 硬件不稳定 | 低（~3–5%） | 重 I/O 触发；能硬复位恢复；eMMC 是旧手机原盘 | 刚使用两天；温度 37–47°C 正常；无 CRC/IO error；若 E1/E2 稳定就可基本排除 | E2/E7：不同时序/健康度；若只在 CQE/HS400ES 开启时挂，偏软件配置而非盘坏 |

> 对历史“相机推流后 / 大量测试后”卡死：那是另一条触发链（CAMSS 无 SOF → oops/teardown 异常 → 热重启后挂；docs/07/10），不要与当前 pacman 场景混为同一个根因；但底层“没有硬锁死检测/看门狗，任何一次异常都变永久躺尸”是共因，所以 P0 的检测/重启措施对两类都有效。

### 5.2 实验前必须做的准备（E0：让失败变得可观测）

1. 更新 recovery cmdline（`scripts/sign_recovery.py:10`）：

```
console=tty0 console=ttyGS0,115200 loglevel=7 keep_bootcon nokaslr irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10 oops=panic
```

- 重签 recovery → 刷 p10 + 写 misc BCB（按 docs/01 流程）→ 重启。
- 主机打开 COM5（115200 8N1）保存日志；同时另开一个 WSL 窗口跑：
  ```sh
  ssh -i ~/.ssh/osborn_key root@172.16.42.1 'journalctl -f -o short-iso' | tee ~/osborn-journal-live.log
  ```
- 手机侧写 sysctl（当前可用部分）：
  ```sh
  cat > /etc/sysctl.d/90-hang.conf <<'EOF'
  kernel.panic_on_oops = 1
  kernel.panic_on_rcu_stall = 1
  kernel.hardlockup_panic = 1
  kernel.softlockup_panic = 1
  kernel.panic = 10
  # 下面两项需内核编入 CONFIG_DETECT_HUNG_TASK 后才存在；现在写入会被 sysctl --system 忽略/告警
  # kernel.hung_task_timeout_secs = 120
  # kernel.hung_task_panic = 1
  EOF
  sysctl --system 2>&1 | tail -5
  sysctl kernel.nmi_watchdog kernel.hardlockup_panic kernel.panic_on_rcu_stall kernel.panic
  ```
- 验证：`dmesg | grep -iE 'Pseudo-NMI|Hard watchdog|NMI not fully'`；`cat /sys/class/tty/console/active` 应含 `ttyGS0`；主机 COM5 应看到启动日志。
- 装好 pmsg 心跳（§3.3）和 `systemd-pstore`（§3.6C）。
- 若 `Pseudo-NMI` 没出现/仍打印 Hard watchdog disabled：不要带着“没有硬锁死检测”做无日志压力试；先重编 buddy 版本（§2.3）再继续。至少也要确保 COM5 日志 + pmsg 在工作。

### 5.3 E1：关闭 CQE（最高信息量、单变量）

- DTB 修改：在 osborn DTS 的 `&sdhc_1` 节点中**删除 `supports-cqe;`**（保留 `mmc-hs400-1_8v; mmc-hs400-enhanced-strobe;` 与供电）：

```dts
&sdhc_1 {
    status = "okay";
    /* 删除: supports-cqe;  —— 测试 CQE 假设 */
    mmc-hs200-1_8v;
    mmc-hs400-1_8v;
    mmc-hs400-enhanced-strobe;
    vmmc-supply = <&vreg_l4b_2p95>;
    vqmmc-supply = <&vreg_l8a_1p8>;
};
```

- 重编 DTB + 重签 recovery + 刷入；启动后确认：
  ```sh
  dmesg | grep -iE 'CQHCI|CQE|Command Queue|HS400'
  # 期望：仍有 "new HS400 Enhanced strobe MMC card"，但不再有 "CQE init: success" / "Command Queue Engine enabled"
  cat /sys/kernel/debug/mmc1/ios | grep -E 'clock|timing|bus width'
  ```
- 压测（按顺序，每项成功后再做下一项；全程主机 COM5 + journald 实时日志开着）：
  ```sh
  # 1) 只读直读 2 GiB，绕过 page cache
  dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=2048 iflag=direct status=progress
  # 2) 随机 4K 直读（需要 fio；先 pacman -Syw fio 或已有则直接跑）
  fio --name=randread --filename=/dev/mmcblk1p49 --rw=randread --bs=4k --direct=1 \
      --ioengine=libaio --iodepth=32 --runtime=600 --time_based --group_reporting
  # 3) 缓冲读 4 GiB（填 page cache；这一步若挂，偏向内存/reclaim 而不是裸 CQE）
  dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=4096 status=progress
  # 4) 写 2 GiB 到临时文件 + fsync（写完删除；不要写裸分区）
  fio --name=write --filename=/root/.iotest.bin --size=2G --rw=write --bs=1M --direct=1 --end_fsync=1
  rm -f /root/.iotest.bin
  # 5) 模拟 pacman：逐包校验，每包之间 sleep，且 pmsg 心跳会记录进度
  for p in $(pacman -Qq); do
      pacman -Qkk "$p" >/dev/null 2>&1 || echo "BAD $p"
      sleep 0.2
  done
  ```
- 判定：
  - **原压力 30–60 分钟无卡死、无 D 状态任务、无 cqhci 错误** → CQE 路径强烈 implicated；把“无 CQE 的 DTB”作为长期配置（或进一步在 CQE 开启下只关 HS400ES，判断是 CQE 本身还是 CQE+ES 组合）。
  - **照样卡死** → CQE 不是充分原因，进入 E3/E5。若卡死前 COM5 最后字节是 `cqhci`/MMC 相关，则即便 E1 仍挂也要结合 E2 看 HS400 时序/供电。

### 5.4 E2：关闭 HS400 Enhanced Strobe（与 E1 组合）

- 在 E1 基础上再去掉 `mmc-hs400-enhanced-strobe;`：
```dts
&sdhc_1 {
    /* 仍无 supports-cqe */
    /delete-property/ mmc-hs400-enhanced-strobe;
};
```
- 期望 `/sys/kernel/debug/mmc1/ios` 显示 `timing spec: mmc HS400`（不再 enhanced strobe），dmesg 不出现 “HS400 Enhanced strobe”。
- 若 E1（无 CQE、有 ES）稳定，而“有 CQE、无 ES”也稳定，只在两者同时开启时挂 → 交互问题；若 E1 稳定而 E2 当然也稳定，则 CQE 是主因。
- 若 E1 仍挂、E2 稳定 → 问题在 HS400ES 时序/信号/供电，CQE 只是放大；可进一步只保留 `mmc-hs200-1_8v`（去掉 `mmc-hs400-1_8v`）降到 HS200 验证。
- 速度代价：HS400→HS200 会明显变慢，但比卡死强；先保证稳定再逐步加回。

### 5.5 E3：GPU / compositor 对照（区分第二嫌疑）

- **E3a：headless（不改 DTB）**
  ```sh
  systemctl stop getty@tty1.service
  systemctl mask getty@tty1.service
  loginctl terminate-user osborn 2>/dev/null || true
  # 或 reboot 后仍保持 masked（mask 持久），确认不再自动起 Hyprland
  pgrep -a 'Hyprland|quickshell|Xwayland' || echo "headless ok"
  ```
  - 恢复：`systemctl unmask getty@tty1.service; systemctl start getty@tty1.service`（或重启）。
  - 在 headless 下重复 E1 的 I/O 压测 / 全量 `pacman -Qkk`（有 P0 日志与 panic 兜底）。
  - 判定：headless 稳定、带桌面复现 → 与 GPU/合成器/内存压力相关；headless 也复现 → 与 GPU 用户态无关，主线走存储/CPU，但仍可能是内核 GPU 空闲电源域（下一步禁用 GPU）。
- **E3b：DT 禁用 Adreno（硬件级排除 GPU）**
  ```dts
  &adreno_gpu {
      status = "disabled";
  };
  ```
  - 参考 wayne #2：禁用 `gpu@5000000` 后 `msm_dpu` 仍可绑定 DSI 面板/提供 fb0，但无 GPU 加速，Hyprland 可能无法启动；作为 headless 测试的加强版。
  - 判定：禁用 GPU 后原 I/O 压力不再挂，而启用 GPU（即使 headless）会挂 → GPU 内核驱动/电源域是触发器；若禁 GPU 仍挂 → 基本排除 Adreno。
  - 观察日志关键字：`gpu fault`、`adreno_idle`、`hangcheck recover!`、`a5xx_irq`、`CP | opcode error`、`timeout waiting to drain ringbuffer`。任何一条出现都直接指向 #96 这类问题。

### 5.6 E4：把“重 I/O”拆成不同负载（定位 CQE/内存/写回哪一段）

在 E0 的可观测环境下，用 E1 同款命令分别测：

| 负载 | 测什么 | 若挂说明 |
| --- | --- | --- |
| `dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=2048 iflag=direct` | 顺序直读，绕过 page cache | eMMC 读/CQE/HS400 基础路径 |
| `fio ... --rw=randread --bs=4k --direct=1 --iodepth=32` | 高队列深度随机读，CQE 多 tag | CQE 队列/错误恢复 |
| 缓冲 `dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=4096` | 页缓存增长 + 内存回收 | 内存/reclaim/GPU shrinker（若直读稳定） |
| `fio ... --rw=write --direct=1 --end_fsync=1` | 写 + flush（DCMD/flush 路径） | 写路径/CQE flush/文件系统 |
| 逐包 `pacman -Qkk` / 分批 `pacman -S` | 真实混合负载（读+校验+CPU+日志） | 真实场景；同时看 pmsg 心跳停在哪 |

同时另开 SSH 采集：`iostat -xz 1`（sysstat）、`vmstat 1`、`cat /proc/pressure/io /proc/pressure/memory`、`dmesg -w`。如果只有缓冲读/全盘校验才挂，而直读随机读不挂，优先怀疑内存回收/GPU，而不是 CQE 裸读。

### 5.7 E5：CPU / idle / 7.3+ 回归对照

- 在 headless、E1（无 CQE）都试过仍挂时：
  1. cmdline 加 `cpuidle.off=1`（必要时加 `nohz=off`），保留 buddy + panic，跑 E4 的 I/O 和 `stress-ng --cpu 8 --timeout 30m` / `stress-ng --vm 2 --vm-bytes 1G --vm-hold 5 --timeout 30m`。
  2. 若 `cpuidle.off=1` 稳定 → 与 idle/RCU 回归或 CPU 电源状态有关；记录并反馈 #33。
  3. 换用 sdm660-mainline 的 `qcom-sdm660-7.2.y`（或文档引用的 7.2.15 提交 `1bb1c3071574704f29e336a2a78f406a14ad9d12`）做同负载对照；若 7.2 稳定、7.4 挂 → 锁定为 7.3+ 回归，报告上游；日常可暂时用 7.2.y 并保留安全补丁策略。
  4. 纯 CPU/内存压力挂 → 指向 CPU/DDR/供电或冷却；检查串口最后日志和温度（当前 37–47°C，非过热）。

### 5.8 E6：外设逐项关闭

- **WiFi**：`nmcli radio wifi off` + `systemctl stop NetworkManager`；要排除 `osborn-wifi-init` 还需下一次测试启动时 mask 它，确认 `wlan0` 不存在；然后跑 E4。若关闭后稳定 → 查 ath10k/remoteproc（但 docs/04 已修，先看 dmesg 是否 `firmware crashed!`）。
- **音频/ADSP**：headless 时用户态 PipeWire 不起；另可 `systemctl --user -M osborn@ stop pipewire pipewire-pulse wireplumber`、`pactl unload-module module-suspend-on-idle` 等；检查 `/sys/class/remoteproc/remoteproc*/state` 与 dmesg 是否有 `qcom_q6v5_pas` 报错。若不用音频也挂，ADSP 可能性下降。
- **相机**：不要 `modprobe qcom-camss imx386`，不要运行 cam/libcamera；当前卡死不涉及相机。
- **USB**：不能关（SSH 依赖），但通过 `console=ttyGS0` 与 pmsg 可判断是 USB gadget 先死还是全系统先死。

### 5.9 E7：eMMC 健康/硬件信息（辅助）

- 安装 `mmc-utils` 后：`mmc extcsd read /dev/mmcblk1 | grep -E 'PRE_EOL|LIFE_TIME|EXT_CSD_REV|CARD_TYPE|HC_ERASE|CACHE' `（只读；看寿命估算与缓存能力）；`mmc cid read /dev/mmcblk1`、`mmc csd read`。eMMC 健康通常不会直接解释“log 停在登录瞬间”，但若 `PRE_EOL_INFO` 已告警，先备份。
- 观察 dmesg 有无 `mmc1: Data CRC error`、`mmc1: Got data interrupt`、`ADMA Err`、`request timeout`。当前启动日志没有。
- 完整复现时若 COM5 最后停在 `cqhci: timeout for tag` → 直接证实 CQE；若停在 GPU 日志或根本没有 OOPS 就静默 → 偏硬挂/外部看门狗需求。

---

## 6. 可执行的止血/缓解措施清单（按性价比排序）

### P0 — 现在做，不需要重编内核

#### 6.1 更新 recovery cmdline（重签 + 刷入即可）

改 `scripts/sign_recovery.py:10`，去掉重复 console、去掉 `panic=-1`、加 `irqchip.gicv3_pseudo_nmi=1`、panic 参数和 `ttyGS0` console：

```python
# scripts/sign_recovery.py:10 附近
cmd = (b'console=tty0 console=ttyGS0,115200 loglevel=7 keep_bootcon nokaslr '
       b'irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 '
       b'panic=10 oops=panic')
```

等价实测 cmdline 字符串（直接复制）：

```
console=tty0 console=ttyGS0,115200 loglevel=7 keep_bootcon nokaslr irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10 oops=panic
```

（原 `ignore_loglevel`/`loglevel=8` 会打印海量 debug，降低 console 吞吐且淹没 pstore；需要定向调试时再加回 `ignore_loglevel`。若需要硬件 UART，再加 `console=ttyMSM0,115200n8 earlycon=msm_serial_dm,0xc170000`。）

按 docs/01 重签 `recovery.img` → 手机上 `dd` 写 `/dev/mmcblk1p10` 并回读校验 → 写 misc BCB → 重启。启动后检查：

```sh
cat /proc/cmdline
cat /sys/class/tty/console/active
dmesg | grep -iE 'Pseudo-NMI|Hard watchdog|NMI not fully|CQE|Command Queue'
sysctl kernel.nmi_watchdog kernel.hardlockup_panic kernel.panic kernel.panic_on_oops
```

#### 6.2 主机侧实时日志 + COM5 抓取

- Windows：`mode COM5 BAUD=115200 PARITY=n DATA=8 STOP=1`，然后用 PuTTY/plink 串口会话记录到文件（plink: `plink -serial COM5 -sercfg 115200,8,n,1,N` 加日志选项，或 PuTTY 的 Session logging 选 “All session output”）。WSL 可用 `socat` 或 Windows 侧捕获。
- WSL Linux 侧另开：`ssh -i ~/.ssh/osborn_key root@172.16.42.1 'journalctl -f -o short-iso' | tee ~/osborn-journal-live.log`。这样即使手机 journald 不再落盘，主机也保留到最后一刻。

#### 6.3 sysctl：panic-on-*（当前可用部分）

```ini
# /etc/sysctl.d/90-hang.conf
kernel.panic_on_oops = 1
kernel.panic_on_rcu_stall = 1
kernel.hardlockup_panic = 1
kernel.softlockup_panic = 1
kernel.panic = 10

# 需重编内核 CONFIG_DETECT_HUNG_TASK=y 后才存在：
# kernel.hung_task_timeout_secs = 120
# kernel.hung_task_panic = 1
# kernel.hung_task_all_cpu_backtrace = 1
```

`sysctl --system`；若某些键不存在会告警并跳过，不影响已有键。注意 `kernel.panic_on_rcu_stall=1` 在真正 RCU stall 时会触发 panic 重启，可能牺牲一次现场但避免永久卡死；先把 COM5/pmsg 日志抓好。

#### 6.4 pmsg 心跳 + journald 更频繁落盘 + systemd-pstore

- pmsg 心跳：§3.3 的脚本 + service。
- journald（`/var/log/journal` 已持久化；默认 SyncIntervalSec=5min，卡死时最后几分钟在 page cache 里丢失）：

```ini
# /etc/systemd/journald.conf.d/10-sync.conf
[Journal]
Storage=persistent
SyncIntervalSec=10s
```
`systemctl restart systemd-journald`；风险操作前手动 `journalctl --sync`。
- `systemctl enable --now systemd-pstore.service`（见 §3.6C）；查看 `/var/lib/systemd/pstore`。
- 注意：journald 再频繁 sync 也救不了“EMMC 已经死了”的场景，所以主机侧 `journalctl -f` 和 COM5 是主力。

#### 6.5 操作习惯：降低触发概率 + 先备份

- **暂停全盘 `pacman -Qkk`**，直到 E1/E2 有结论；改为逐包循环（每包 `sleep 0.2`），并先开 pmsg 心跳/COM5 日志。
- 大更新分小批（每次 5–10 个包），下载与解压分开：
  ```sh
  pacman -Syw --noconfirm <pkgs>      # 只下载到缓存
  sync
  nice -n 10 ionice -c2 -n7 pacman -S --needed --noconfirm <pkgs>   # 分批安装
  sync
  ```
- 避免在装包/全盘校验同时运行大量 GPU/内存负载（先停 quickshell/Hyprland 或至少别开浏览器/视频）。
- 降低一次性脏页回写冲击（可选）：
  ```sh
  sysctl -w vm.dirty_background_bytes=67108864   # 64 MiB
  sysctl -w vm.dirty_bytes=268435456             # 256 MiB
  ```
  写入 `/etc/sysctl.d/80-io.conf` 持久化。zram 1.8G 未用，保持；`vm.swappiness` 可设 100（zram 常规做法），但这不是 I/O 卡死的根治。
- 备份（小备份现在做；全量等 E1/E2 稳定后做）：

临界小备份（主机/WSL 拉取）：
```sh
mkdir -p /mnt/c/backup/osborn
ssh -i ~/.ssh/osborn_key root@172.16.42.1 \
  'tar -C / -cpf - etc root/var/lib/pacman/local home/osborn/.config/hypr home/osborn/.bash_profile home/osborn/.local/share/omarchy 2>/dev/null' \
  | zstd -T0 > /mnt/c/backup/osborn/osborn-critical-$(date +%F).tar.zst
```

全量 rootfs（排除虚拟文件系统/缓存/日志；47 GiB 盘主要数据量取决于已装软件）：
```sh
ssh -i ~/.ssh/osborn_key root@172.16.42.1 \
  'tar -C / -cpf - --one-file-system \
     --exclude=./proc --exclude=./sys --exclude=./dev --exclude=./run --exclude=./tmp \
     --exclude=./var/cache/pacman/pkg --exclude=./var/log/journal --exclude=./var/lib/systemd/pstore \
     . 2>/dev/null' \
  | zstd -T0 > /mnt/c/backup/osborn/osborn-root-$(date +%F).tar.zst
```
（此命令本身是重 I/O，务必在 E1/E2 稳定或至少 P0 日志/panic 生效后执行。）另外每次装包前可 `cp -a /var/lib/pacman/local /root/pacman-local-$(date +%F)`，几 MB 而已。

### P1 — 下一个刷机窗口做

1. **E1：无 CQE 的 DTB**（§5.3）。若稳定，长期保留 `supports-cqe` 删除；并把“有/无 CQE 的两次日志”对比结果补进项目 docs/10。
2. **E2：HS400ES 对照**（§5.4），决定最终时序配置（CQE off + HS400ES / CQE off + HS400 / HS200）。
3. **可选实验性硬件看门狗节点**（§2.5）：单独一轮，先确认 probe 不异常，再接 systemd。

### P2 — 重编内核时一起做的配置（`osborn/mainline-build/linux`）

```sh
cd <linux-7.4.0-sdm660>
scripts/config \
  --enable HARDLOCKUP_DETECTOR \
  --enable HARDLOCKUP_DETECTOR_PREFER_BUDDY \
  --disable HARDLOCKUP_DETECTOR_PERF \
  --enable DETECT_HUNG_TASK \
  --set-val DEFAULT_HUNG_TASK_TIMEOUT 120 \
  --set-val BOOTPARAM_HUNG_TASK_PANIC 1 \
  --module SOFT_WATCHDOG \
  --enable PSTORE_FTRACE \
  --module NETCONSOLE \
  --enable NETCONSOLE_DYNAMIC
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
grep -E 'HARDLOCKUP_DETECTOR|DETECT_HUNG_TASK|BOOTPARAM_HUNG_TASK_PANIC|SOFT_WATCHDOG|PSTORE_FTRACE|NETCONSOLE' .config
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image modules
```

- 重编后按项目流程更新 `/lib/modules/7.4.0-sdm660`（含新增 `softdog.ko`、`netconsole.ko`）并重签 recovery。
- 这样 `hung_task_timeout_secs/hung_task_panic/hung_task_all_cpu_backtrace` 才会出现；在 `/etc/sysctl.d/90-hang.conf` 取消注释。
- 若 pseudo-NMI 在 E0 已经成功（`nmi_watchdog=1` 且无 “Hard watchdog disabled”），可以**不**切 buddy；但 buddy 不依赖 NMI、社区在 sdm660 上已有 22 秒捕获先例，作为第二层也合理（注意两者不能同时编，选一个）。可以先在 E0 验证 pseudo-NMI；失败再切 buddy。

#### 软件看门狗（softdog）+ systemd RuntimeWatchdog

```sh
# 重编并安装 softdog.ko 后
echo softdog > /etc/modules-load.d/softdog.conf
modprobe softdog
ls -l /dev/watchdog*             # 期望 /dev/watchdog 或 /dev/watchdog0
cat /sys/class/watchdog/watchdog0/identity   # Software Watchdog
```

```ini
# /etc/systemd/system.conf.d/10-watchdog.conf
[Manager]
RuntimeWatchdogSec=15s
RebootWatchdogSec=2min
ShutdownWatchdogSec=10min
```

```sh
systemctl daemon-reexec    # 或重启；之后检查
systemctl show -p RuntimeWatchdogUSec -p WatchdogDevice
journalctl -b -u systemd --no-pager | grep -i watchdog | tail
```

- 若之后 E1 验证成功并加了硬件 `qcom-wdt`，同一份 systemd 配置会自动改用 `/dev/watchdog0`（硬件）；先确认 `/sys/class/watchdog/watchdog0/identity` 是哪个设备。
- 局限再强调：softdog 是定时器软看门狗，**全 CPU 关中断硬锁死时不触发**；它只负责“systemd/用户态/调度还活着但没人喂狗”的情况。不要把 softdog 当作 CQE 挂起或 hard lockup 的完整解。

### P3 — 观察、上游与长期项

- 记录每次挂死时：COM5 最后 100 行、host `journalctl -f` 最后 100 行、pmsg 最后心跳、`dmesg` 中 GPU/CQE/RCU 关键字、重启后 pstore 文件；整理成 `docs/10` 的表格。
- 若确认 CQE 问题：可测试把 v5 CQE recovery 系列（尤其 4/4 `Reset card before final CQE recovery retry`）打到 7.4.0 上；或在本地把 `sdhci-msm` 的 `cqe_recovery_reset_always` 强制改写为“错误恢复时直接 `sdhci_msm_reset`”做验证。向 sdm660-mainline 反馈时附上 `supports-cqe` 开/关对照和 `cqhci` 日志。
- 若确认 GPU：在 #96 下附 COM5/journal 最后日志、Mesa 版本、quickshell/Hyprland 场景；可试 `FD_MESA_DEBUG=noblit` 或软件渲染（性能差）作为临时缓解，或 headless。
- 若确认 7.3+ RCU stall：在 #33 附 osborn 的 `/sys/devices/system/cpu/cpu*/cpuidle/state*/usage`、`cpuidle.off=1` 对照、7.2.y 对照。
- 外设：WiFi 不做新固件实验（保持现在能扫描的 board-2/firmware-5）；相机等 PR #270 合并后再试；蓝牙问题单独处理。

---

## 7. 精确补丁/函数/提交链接索引

**源码（本地树 tip）**

- 锁死检测失败消息与流程：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/watchdog.c#L1341
- perf 探测：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/watchdog_perf.c#L259
- arm64 NMI 可用性：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/arch/arm64/kernel/watchdog_hld.c
- GICv3 pseudo-NMI 开关：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/irqchip/irq-gic-v3.c
- ARM64_PSEUDO_NMI Kconfig 说明：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/arch/arm64/Kconfig
- sdm660_defconfig：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/arch/arm64/configs/sdm660_defconfig
- buddy 检测器：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/watchdog_buddy.c
- Kconfig（buddy/hung task）：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/lib/Kconfig.debug
- qcom-wdt 驱动（kpss 偏移）：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/watchdog/qcom-wdt.c
- pstore/ramoops 配置与绑定：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/fs/pstore/Kconfig 、https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/Documentation/devicetree/bindings/reserved-memory/ramoops.yaml
- sdm630.dtsi（GICv3、sleep_clk、sdhc_1）：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/arch/arm64/boot/dts/qcom/sdm630.dtsi
- sdhci-msm.c（CQE 使能/恢复、HS400 时钟）：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/mmc/host/sdhci-msm.c
- cqhci-core.c：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/mmc/host/cqhci-core.c
- u_serial.c（`U_SERIAL_CONSOLE` / `ttyGS` console）：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/drivers/usb/gadget/function/u_serial.c
- 7.4 panic 新参数：https://github.com/sdm660-mainline/linux/blob/8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0/kernel/panic.c

**上游文档**

- kernel-parameters（`irqchip.gicv3_pseudo_nmi`、`panic=`、`nmi_watchdog=`、`softlockup_panic=`、`hung_task_panic=`）：https://docs.kernel.org/admin-guide/kernel-parameters.html
- ramoops 文档：`Documentation/admin-guide/ramoops.rst`（kernel 树内）
- netconsole 文档：https://docs.kernel.org/networking/netconsole.html
- systemd `system.conf`（RuntimeWatchdogSec 等）：https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html
- systemd-pstore：https://www.freedesktop.org/software/systemd/man/latest/systemd-pstore.service.html

**sdm660-mainline 仓库**

- Linux 树：https://github.com/sdm660-mainline/linux （branch `sdm660-7.4.0`，tip `8bd4d00fcc281f89eaa5fbff60638b6325d3f5a0`）
- Issue #96：https://github.com/sdm660-mainline/linux/issues/96
- Issue #33：https://github.com/sdm660-mainline/linux/issues/33
- PR #240：https://github.com/sdm660-mainline/linux/pull/240
- PR #249：https://github.com/sdm660-mainline/linux/pull/249
- PR #47（clover ramoops）：https://github.com/sdm660-mainline/linux/pull/47
- PR #59（lavender/clover SD/eMMC）：https://github.com/sdm660-mainline/linux/pull/59
- Issue #226 / PR #238 / PR #252（a5xx GPU 修复）：https://github.com/sdm660-mainline/linux/issues/226 ，https://github.com/sdm660-mainline/linux/pull/238 ，https://github.com/sdm660-mainline/linux/pull/252
- PR #236（PM660 SMBx 看门狗）：https://github.com/sdm660-mainline/linux/pull/236
- PR #274（ADSP 重启）：https://github.com/sdm660-mainline/linux/pull/274
- PR #270（CAMSS 未合并）：https://github.com/sdm660-mainline/linux/pull/270
- PR #228（USB suspend）：https://github.com/sdm660-mainline/linux/pull/228
- Issue #243（WCN3990 认证超时）：https://github.com/sdm660-mainline/linux/issues/243
- Issue #199（whyred modem/IPA2）：https://github.com/sdm660-mainline/linux/issues/199

**其他**

- xiaomi-wayne-debian-sdm660 issue #2（GPU 引发 hard lockup + seccomp BPF SSH 卡死）：https://github.com/jakecommon/xiaomi-wayne-debian-sdm660/issues/2
- OmaMobile PR #370（SM8250 64-bit DMA 特例）：https://github.com/omamobile/linux-omamobile/pull/370
- LineageOS sdm660 下游 watchdog_v2.c（寄存器布局证据）：https://github.com/LineageOS/android_kernel_xiaomi_sdm660/blob/lineage-20/drivers/soc/qcom/watchdog_v2.c
- 上游提交 `b1f856b`（HS400 过渡时钟）：https://github.com/torvalds/linux/commit/b1f856b1727c2eaa4be2c6d7cd7a8ed052bbeb87
- 上游提交 `aea62c7`（CQHCI_HALT 检查）：https://github.com/torvalds/linux/commit/aea62c744a9ae2a8247c54ec42138405216414da
- Patchwork：CQE recovery v5 4/4 https://patchwork.kernel.org/project/linux-mmc/patch/20261224-cqe-recovery-fix-v5-4-ff13d46fb4b3@chromium.org/ ；force hw reset https://patchwork.kernel.org/project/linux-mmc/patch/20250514111155.10896-3-quic_sartgarg@quicinc.com/ ；disable CQE for ICE legacy https://patchwork.kernel.org/project/linux-mmc/patch/20251224101050.3497746-1-quic_mdalam@quicinc.com/ ；keep CQE enabled RFC https://patchwork.kernel.org/project/linux-mmc/patch/20260623140401.80963-1-pengpeng@iscas.ac.cn/

---

## 8. 给主会话的简短交接

1. **先确认手机现状**：14:36 UTC 起 `172.16.42.1` ping 不通（NCM 网卡 Up），最后一次只读诊断正常；可能又卡死，必要时硬复位。
2. **最高优先动作**：改 `scripts/sign_recovery.py:10` 的 cmdline，加入 `console=ttyGS0,115200`、`irqchip.gicv3_pseudo_nmi=1`、`nmi_watchdog=panic softlockup_panic=1 panic=10 oops=panic`，重签刷 recovery；主机 COM5 保存日志；写 sysctl、pmsg 心跳、journald sync、systemd-pstore。
3. **第一个根因实验**：DTB 删除 `supports-cqe;`（E1），用同样 I/O 压测；若稳定，问题基本锁定 CQE/HS400 路径。若不稳，做 headless/禁 GPU（E3），再做 7.2.y 或 `cpuidle.off=1` 对照（E5）。
4. **不要忘记**：当前两次失败前的日志停在 SSH 登录/user manager，不能因为 `pacman` 输出没进 journal 就认为它不是触发；EMMC 先失去写能力完全可能让 journald 的后续输出全部丢失。暂停全盘 `pacman -Qkk`，先做小备份。
