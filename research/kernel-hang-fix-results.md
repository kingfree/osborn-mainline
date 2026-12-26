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
