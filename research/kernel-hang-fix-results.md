# 整机硬卡死：P0 / E1 / P2 实机结果（2026-12-27）

承接 `research/kernel-hang-research.md`。本文记录在 osborn 真机上执行的 P0、E1 实验、可控复现方法、ramoops/console 实测限制，以及 P2 诊断内核重编时踩到的模块 ABI 坑。

## 1. 结论摘要

| 项 | 结果 |
| --- | --- |
| P0 cmdline（pseudo-NMI + panic） | **成功**：`nmi_watchdog=1`、GICv3 Pseudo-NMI 启用、`Hard watchdog permanently disabled` 消失；panic 后 10 s 自动重启实测有效（sysrq-trigger crash）。 |
| ramoops / pstore 跨重启 | **不可用**：受控 panic 重启后 `/sys/fs/pstore`、`/var/lib/systemd/pstore` 仍为空（pmsg 标记也消失）→ ABL/DDR 初始化清掉 RAM。不要依赖它抓硬挂。 |
| ttyGS0 console 输出 panic 栈 | **不可用**：`u_serial.c gs_console_write()` 只把数据塞 kfifo + `schedule_work`，panic 停掉 workqueue 后不会发出。它只适合记录崩溃前健康上下文的 live printk（需把 `kernel.printk` 提到 7 4 1 7，因为 ABL 会在 cmdline 末尾追加 `loglevel=0`）。 |
| E1：DTB 删除 `supports-cqe;` | **单独不够**：CQE 确实关闭（无 CQHCI/CQE init/Command Queue Engine；仍是 HS400 Enhanced Strobe、192 MHz、8-bit、ADMA 64-bit），但缓冲写 + fsync 仍稳定触发整机 panic 重启。 |
| 可控复现 | `dd if=/dev/zero of=/var/tmp/.iotest2.bin bs=1M count=1024 conv=fsync status=none`（缓冲写 1 GiB + fsync）在 E1(kernel #2) 下两次都触发；直读/缓冲读/直写 2 GiB 均不触发。 |
| P2 诊断内核 | 需用 **netconsole over wlan0** 才能拿到 panic 栈（host UDP 6666）。首次重建因 `DETECT_HUNG_TASK_BLOCKER` 等 config 改变结构体布局，与旧模块 ABI 不匹配导致开机 `osborn-wifi-init` 阶段 NULL 解引用重启循环；已修正（禁用 BLOCKER + 全量重编模块树）。 |

## 2. P0 已验证的启动日志与 sysctl

新 cmdline（Android boot header 与 DTB chosen/bootargs 同串）：

```
console=tty0 console=ttyGS0,115200 loglevel=7 keep_bootcon nokaslr irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10 oops=panic
```

注意：ABL 会把自身参数（含 `loglevel=0`）追加在最后，cmdline 里的 `loglevel=7` 会被覆盖。
而 7.4 的 `console_verbose()` 实现是 `if (console_loglevel && !printk_console_no_auto_verbose) console_loglevel = MOTORMOUTH;`——
`console_loglevel=0` 时 panic/oops 也不会打印到 console。因此必须在系统启动后用 `/etc/sysctl.d/90-hang.conf` 写 `kernel.printk = 7 4 1 7`。

dmesg 证据（P0 boot，kernel #2 + 原 DTB）：

```
[    0.75] hw perfevents: enabled with armv8_pmuv3 PMU driver, 7 (0,8000003f) counters available, using NMIs
[    0.76] NMI watchdog: Enabled. Permanently consumes one hw-PMU counter.
[    2.00] osborn-fl| [    0.009] GICv3: Pseudo-NMIs enabled using forced ICC_PMR_EL1 synchronisation
```

不再出现 `watchdog: NMI not fully supported` / `watchdog: Hard watchdog permanently disabled`。
`/sys/class/tty/console/active` = `tty0 ttyGS0`；`sysctl kernel.nmi_watchdog kernel.hardlockup_panic kernel.softlockup_panic kernel.panic kernel.panic_on_oops kernel.panic_on_rcu_stall` 依次为 `1 1 1 10 1 1`。

sysrq crash 测试（`echo c > /proc/sysrq-trigger`，当时 printk=7 且 ttyGS0 console 在线）：
COM5 只收到 `sysrq: Trigger a crash`，随后 ~19 s 手机复位并重新启动（10 s panic wait + 复位 + 启动），无 `Kernel panic` 文本；
重启后 pstore 仍为空 → 证实两件事：panic=10 自动重启有效；pstore 不跨重启、gs console 不输出 panic。

## 3. E1 实验（无 CQE）

DTB：在运行中的 DTB（osborn-camera.dtb 反编译源）的 `mmc@c0c4000` 节点删除 `supports-cqe;`，保留 `mmc-hs200-1_8v; mmc-hs400-1_8v; mmc-hs400-enhanced-strobe;` 与供电。

启动验证：
```
[    0.92] mmc1: SDHCI controller on c0c4000.mmc [c0c4000.mmc] using ADMA 64-bit
[    1.01] mmc1: new HS400 Enhanced strobe MMC card at address 0001
ios: actual clock 192000000 Hz, bus width 8 bits, timing spec 10 (mmc HS400 enhanced strobe), signal 1.80 V
```
无 `CQHCI version`、无 `CQE init: success`、无 `Command Queue Engine enabled`；`/sys/kernel/debug/mmc1/mmc1:0001/` 下无 cqe 状态。

压测（E1，kernel #2）：
1. `dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=2048 iflag=direct` → 10.2 s OK
2. `dd if=/dev/mmcblk1p49 of=/dev/null bs=1M count=4096`（缓冲读 4 GiB）→ 17.9 s OK
3. `dd if=/dev/zero of=/var/tmp/.iotest.bin bs=1M count=2048 oflag=direct conv=fsync` → 31.1 s OK
4. `dd if=/dev/zero of=/var/tmp/.iotest2.bin bs=1M count=1024 conv=fsync`（缓冲写 1 GiB + fsync）→ **整机 panic → 10 s 后自动重启**（两次复现：B1 之后一次；新启动后单独一次；约 40–55 s 内发生）

所以 **CQE 不是触发该卡死的必要条件**；触发面在「缓冲写 + 回写/fsync」路径（可能涉及 sdhci ADMA 写、ext4/jbd2、内存回收、GPU shrinker 或 7.3+ RCU/CPU 回归），必须拿到 panic 栈再定。

## 4. P2 诊断内核与教训（重要）

目标：CONFIG_NETCONSOLE=m + CONFIG_NETCONSOLE_DYNAMIC=y（netconsole over wlan0 → 主机 UDP 6666，可跨 panic 发送）、CONFIG_DETECT_HUNG_TASK=y + DEFAULT_HUNG_TASK_TIMEOUT=120、CONFIG_SOFT_WATCHDOG=m、CONFIG_PSTORE_BLK=m（备选，可写块设备）。

第一次重建后启动循环崩溃：
```
remoteproc remoteproc0: powering up 4080000.remoteproc
remoteproc remoteproc0: Booting fw image qcom/sdm660/osborn/mba.mbn, size 238256
Unable to handle kernel NULL pointer dereference at virtual address 0000000000000180
```
每次开机 12.6 s 处（systemd 启动 `osborn-wifi-init` 加载 mpss 时）崩，panic 10 s 后重启，循环 ~25 s。

根因：`scripts/config --enable DETECT_HUNG_TASK` 后 `olddefconfig` 自动打开 `CONFIG_DETECT_HUNG_TASK_BLOCKER=y`（`lib/Kconfig.debug` 默认 y），它给 `struct rw_semaphore`/`struct semaphore`/`struct task_struct` 加字段；`CONFIG_NET_POLL_CONTROLLER=y`（NETCONSOLE 需要）给 `struct net_device_ops` 加 `ndo_poll_controller`；`CONFIG_PRINTK_EXECUTION_CTX=y`（NETCONSOLE_DYNAMIC select）给 `struct console` 加字段。
手机 `/lib/modules/7.4.0-sdm660` 中的旧模块（qcom_q6v5_mss.ko 等）是按旧 config 编译的；内核未开 CONFIG_MODVERSIONS，vermagic 字符串不变，于是加载成功但结构体布局错位 → NULL 解引用。

规则：
- **改内核 config 后必须同批重编并替换整个 /lib/modules/7.4.0-sdm660**（凡改变模块可见结构体布局的选项：DETECT_HUNG_TASK_BLOCKER、NET_POLL_CONTROLLER、PRINTK_EXECUTION_CTX 等）。
- 开 `CONFIG_DETECT_HUNG_TASK` 时显式 `--disable DETECT_HUNG_TASK_BLOCKER`。
- netconsole 必须 built-in 或模块与内核同 config；wlan0 走 ath10k_snoc 的 NAPI（`netpoll_poll_dev()` 轮询 `dev->napi_list`），`usb0` 的 NCM gadget 不能用于 netpoll。
- 手机 IP 每次启动会变（Wi-Fi MAC 随机），用 `scripts/hang-fix/netconsole-up.sh` 启动时读取 wlan0 IP 再 `modprobe netconsole`；主机需放行 UDP 6666 并在同网段监听（host 192.168.0.10 可达；192.168.0.134 不通）。
- 第 2 次构建（修正后，**尚未上机验证**）：config 相对 #2 只多 `NETCONSOLE=m/NETCONSOLE_DYNAMIC=y/NETPOLL=y/NET_POLL_CONTROLLER=y/PRINTK_EXECUTION_CTX=y/DETECT_HUNG_TASK=y(120s, BLOCKER off)/SOFT_WATCHDOG=m/PSTORE_BLK=m`；`build2/Image` = 7.4.0-sdm660 #5（sha256 `2d4d8d3d…`）；全量模块 tar `build2/modules-7.4.0-sdm660.tar.zst`（785 个 ko.zst，sha256 `fe38d9cc…`）；recovery 镜像 `images/kx_recovery_e1p2b.img`（sha256 `f2a29333…`）。恢复访问后：先 EDL 刷回 `kx_recovery_e1.img`(#2+E1) → SSH 里替换全量模块树 → 再 dd 刷 `kx_recovery_e1p2b.img` → 复现缓冲写并读取主机 netconsole 日志中的 panic 栈。

## 5. 下一步（恢复访问后）

1. 用 EDL 刷回已知可用镜像（kernel #2 + E1，`kx_recovery_e1.img`，sha256 `8dd3ec4a…`）恢复系统（与旧模块匹配）。
2. SSH 安装修复后的全量模块树（`modules-7.4.0-sdm660.tar.zst`）并 `depmod`。
3. 刷入 `kx_recovery_e1p2b.img`（修复后的诊断内核 + E1 DTB + P0 cmdline），确认 netconsole 启动成功（发 `<3>KXTEST` 到 /dev/kmsg 能在主机 netconsole.log 看到）。
4. 复现 `dd ... bs=1M count=1024 conv=fsync`，从 netconsole 日志取完整 panic/oops/hardlockup 栈（含符号），据此决定后续：eMMC 写路径/HS400ES（E2）、GPU/Adreno（E3b DT 禁用 gpu）、cpuidle/7.2 对照（E5）、pstore_blk 等。
5. 若 netconsole 在 panic 中也失败，启用 PSTORE_BLK 到 p27（需与 initramfs logfs 槽位错开）或排查硬锁死时 WiFi 是否已受累。

## 6. 本次镜像/文件（主机 Temp/opencode/kernel-fix/）

- `images/kx_recovery_p0.img` `4bf4039d…`：kernel #2 + 原 DTB + P0 cmdline（验证 P0 用）
- `images/kx_recovery_e1.img` `8dd3ec4a…`：kernel #2 + E1 DTB + P0 cmdline（已知可用）
- `images/kx_recovery_e1p2.img` `6185ea96…`：坏的内核 #4（不要用；当前 p10 上）
- `backup/p10-d828ca05-kx_recovery_cam.img`：刷机前 p10（原始运行镜像 `d828ca05…`）
- 重签密钥：AOSP 公开 testkey 重新下载校验（用旧 cmdline+原 DTB 重签可逐字节复现 `d828ca05…`）


## 7. 2026-12-27 恢复 + 根因缩小：不是 eMMC/CQE，而是「内存压力 + msm/桌面」下 CPU 静默冻结

### 7.1 恢复与部署
- `kernel-fix/edl_flash_kernel.py`：一步式 EDL 救援（Sahara 上传 loader，处理 0x12 READ_DATA64 → 同一会话 Firehose 配置 `ZLPAwareHost="0"` → 刷 p10 + misc BCB → 回读 SHA256 → power reset）。成功刷回 kernel #2+E1，随后 `deploy_fixed_kernel.sh` 部署了 kernel #5 + 全量重编模块树（7.4.0-sdm660 #5）。
- netconsole（wlan0，普通上下文）验证可用；panic 上下文下 wlan0 与 usb0 都发不出（受控 sysrq crash 验证）；`pstore_blk` best_effort 在 panic（irqs_disabled）下被内核拒绝；ramoops 不跨重启。

### 7.2 新诊断方法（不靠 panic 输出）
- 关闭所有 panic 触发器（`panic_on_oops/panic_on_rcu_stall/panic_on_warn=0`、`nmi_watchdog=0`、`hardlockup_panic=softlockup_panic=hung_task_panic=0`），用 `systemd-run -p CPUAffinity=N` 给 8 个 CPU 各挂一个独立看门狗（`kernel-fix/hw.sh`）：到期把 `/sys/kernel/tracing/trace` 经 TCP 发到主机 192.168.0.10:7777，再 `echo b > /proc/sysrq-trigger` 自动重启（/tmp 上的 nohup 会随 SSH session 消失，必须用 systemd-run）。
- 事件追踪（sched_switch/irq/softirq/mmc/block）+ 函数追踪（`current_tracer=function`，全 CPU 时 buffer 1024KB/cpu）；注意内存压力下先落盘会卡住，要先发 TCP。

### 7.3 现场结论
- 卡死时：某个 CPU（多次为 CPU3，也见 CPU1/CPU2）在普通内核代码里**瞬间静默停住**：IRQ 是开的、4ms 定时器中断原本规律，之后既无 oops/panic 文本，也不再响应任何 IRQ/IPI/伪 NMI。函数级现场：`dd` 在 tmpfs 写路径的 `__folio_batch_add_and_move <- folio_add_lru`；`kcompactd0` 在 `copy_highpage <- folio_mc_copy <- migrate_folio`；ext4 写路径的 `up_write <- ext4_da_map_blocks`；另一次是 `sched_switch → dd` 之后立刻无声。
- 其余 CPU 随后卡在 `smp_call_function_many_cond`（sshd-auth 的 seccomp BPF JIT `kick_all_cpus_sync`、khugepaged 的 `lru_add_drain_all`、kcompactd 的 `invalidate_bh_lrus`），RCU stall → 22s 后 `panic_on_rcu_stall` + `panic=10` 自动重启（所以默认 sysctl 下会自己重启恢复）。
- **触发条件是内存压力**，不是 eMMC/CQE：tmpfs 填到 ~2–2.5GB 即可稳定触发（完全无磁盘写）；1GiB 缓冲写+fsync 只是靠桌面 (~1.5GB) + 1GiB 脏页制造压力。直接对块设备 `/dev/mmcblk1p43/44` 做 1GiB 缓冲写+fsync 不卡；`swapoff -a` 后仍卡（排除 zram）；禁用深度 cpuidle（仅 WFI）仍卡；`THP=never`+`compaction_proactiveness=0` 仍卡；GPU `power/control=on` + devfreq performance 仍卡。
- **msm/桌面相关**：`modprobe.d` 临时 `blacklist msm`（无 GPU/DPU）后，tmpfs 填 3000MB 用 8s 完成、3 次 1GiB dd+fsync 全过；桌面（Hyprland+quickshell）运行时填 tmpfs 到 2000→2500MB 稳定复现卡死；干净停掉桌面后填 3000MB 两次通过。即需要「活动桌面/msm GPU/DRM + 内存压力」。
- 与社区 issue `sdm660-mainline/linux#96`（Kernel deadlock/hang/stall，自 2025-06 未解）现象一致：RCU stall + 某 CPU 不响应 NMI + 其他 CPU 卡在 smp_call_function，社区也怀疑 GPU/DRM（GPU fault、DRM 节点权限等线索）。
- 排查中产生的临时文件已清理；p43(system)/p44(cache) 分区被原始写测试覆盖（主线未使用）。

### 7.4 下一步候选
1. 在 7.4 源码上做 CPU 冻结点的定向实验：`iommu.strict=0` / `cgroup_disable=memory`（cmdline，可在系统内重签 p10 + dd 刷写，无需 EDL）；STMMU/GPU 相关。
2. 尝试 7.2.15 / 7.3.y 分支对照（社区报 7.2.15 较稳），需移植 osborn DTS。
3. 在 msm/a5xx/SMMU 路径上找上游 7.5 修复（mainline 2026-11/12 有 fbdev/GPU/arm-smmu-qcom identity domain 等改动）。

