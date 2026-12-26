# 01 · 引导链：自签 recovery、DTB、initramfs、rootfs、EDL

## 1. 前置：内核与 DTB

内核源码：`sdm660-mainline/linux` 分支 `sdm660-7.4.0`（Linux 7.4.0），设备树 `files/dts/sdm660-smartisan-osborn.dts`（放在 `arch/arm64/boot/dts/qcom/` 并加入 Makefile）。

```sh
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- sdm660_defconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j$(nproc) Image qcom/sdm660-smartisan-osborn.dtb
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH=$PWD/modstage modules_install
```

我们要的是**编译后的 DTB**（`arch/arm64/boot/dts/qcom/sdm660-smartisan-osborn.dtb`），并做以下修正（缺一个都会黑屏/900e/卡死）：

1. **`/memory` 节点必须叫 `memory`**（不是 `memory@80000000`），`reg = <0 0 0 0>` 由 ABL 填：
   ```dts
   memory { device_type = "memory"; reg = <0x00 0x00 0x00 0x00>; };
   ```
2. **根节点 IDs**（ABL 匹配）：`qcom,msm-id = <0x13d 0x00>`、`qcom,board-id = <0x1000b 0x00>`、`qcom,pmic-id = <0x1001b 0x101011a 0x00 0x00 0x1001b 0x201011a 0x00 0x00>`。
3. **`ramoops@17a000000`**（reserved-memory 内，4 MiB，`record-size=0x40000`、`console-size=0x200000`、`pmsg-size=0x80000`）：黑屏时可以在 900e Sahara MEMORY_DEBUG 里读回 pstore console（`scripts/sahara_dump_ramoops.py` 思路，未入库）。
4. **`reboot-mode@65c`**（syscon-reboot-mode，IMEM `sram@146bf000` 0x65c）：让正常 `reboot` 写 Qualcomm restart reason `0x77665501`，否则 ABL 可能进 900e。
5. **`gpio-reserved-ranges = <0 4>, <8 4>`**：TLMM 的 GPIO0–3 受保护（原厂保留）；pinctrl probe 读这些 GPIO 会总线挂死 → 必须保留 0–3。
6. 调试 cmdline：`console=tty0 loglevel=8 ignore_loglevel keep_bootcon panic=-1 nokaslr`（正式用可去掉 debug 选项）。

> 踩坑：首次黑屏就是 `memory@80000000` 没被 ABL 填内存 + pinctrl 读到 GPIO0–3 挂死。用 ramoops + Sahara 900e 读回 console 才定位。

## 2. 持久 initramfs（`scripts/persist-initramfs/`）

基于原厂 recovery 的 initramfs 改的 busybox init：

- 起 USB configfs gadget：**CDC NCM + ACM**（`idVendor=0x1d6b idProduct=0x0104`，NCM 给 usb0 配 172.16.42.1/24），启动 dropbear（root，公钥 `authorized_keys` + 密码）与 raw TCP shell 2323（救援）。
- 挂 `/dev/mmcblk1p49` 到 `/newroot`（ext4），成功则搬 `/proc /sys /dev` 并 `switch_root /newroot /sbin/init`；挂载失败退回 busybox + dropbear shell。
- 日志写 `/dev/kmsg` 和 `logfs` p27（可选）。
- `fetch-alpine.py` / `build-initramfs.sh`：从 Alpine 拉 busybox/dropbear 等打成 `initramfs-persist.cpio.gz`；`mk_persist_init.py` 是生成 init 的脚本。

产物：`initramfs-persist.cpio.gz`（原项目 `osborn/night-research/initramfs-persist.cpio.gz`）。

## 3. 自签 recovery 镜像（`scripts/sign_recovery.py`）

镜像格式 = Android boot v0（`ANDROID!` header, page 4096）：

- kernel = `gzip(Image, mtime=0) + DTB`；
- ramdisk = `initramfs-persist.cpio.gz`；
- cmdline = `console=tty0 loglevel=8 ignore_loglevel keep_bootcon panic=-1 nokaslr`；
- 镜像补齐到 64 MiB，之后是 **AVB BootSignature**：
  - 签名的公钥就是 AOSP **testkey**（`/tmp/keys/testkey.pem` + `testkey.x509.der`；需要自己从 AOSP `build/make/target/product/security/` 生成/放置，仓库不含私钥）；
  - 待签数据 = image + AVB footer 属性（`/recovery` + 签名偏移），用 `openssl dgst -sha256 -sign` 签，再包成 DER 的 BootSignature（algorithm sha256WithRSAEncryption + attributes + signature）；
  - 最后追加 `~Module signature appended~\n` 之类的尾标记（按 AOSP boot_signature 格式写 `boot_sig`）。
- 运行 `scripts/sign_recovery.py` 生成 `kx_recovery_signedN.img`（脚本里路径按需要改）。

**misc 分区**：写 Android BCB：offset 0 `"boot-recovery"`，offset 64 `"recovery\n"`，共 2 MiB（`scripts/fh_flash_recovery.py` 同时写 recovery + misc）。

## 4. 首次刷入（EDL / 9008）

前提（锁定 BL 下唯一可写手段）：

1. 进入 fastboot：原厂 Android `adb reboot bootloader`；或主线里清零 `/dev/mmcblk1p10` 头 4 KiB 后 `reboot -f`（验签失败 ABL 自动进 fastboot 18d1:d00d，需 20–50 s）。
2. `fastboot oem reboot-edl` → 设备消失 → **拔插数据线** → 出现 `05c6:9008`；Windows 用 usbipd-win 把设备 attach 进 WSL（`usbipd bind/attach --wsl`），WSL 里 `sudo rmmod qcserial`。
3. 用 bkerler/edl 的匹配 loader（PK hash `7e425bcb25364725…` → `sdm660_peek_7e42.bin`）走 Sahara 上传；firehose 配置 **`ZLPAwareHost="0"`**（`ZlpAwareHost=1` 时 ZLP 会让 loader 挂起），`MaxPayloadSizeToTargetInBytes=1048576`，eMMC。
4. 写之前**必须先 drain IN 端点**（loader 会主动灌 XML 日志）；program XML → bulk OUT 写数据（长度必须 = sectors×512，不足补 0）→ 读 ACK → 回读校验。
5. `scripts/fh_lib.py`（drain/configure/read/program）和 `scripts/fh_flash_recovery.py`（写 recovery p10 LBA 524288 + misc p36 LBA 1515544，并回读 SHA256，最后 power reset）就是最终用的实现。完成后第一次开机即进入 Arch。

后续更新 recovery：系统内直接 `dd if=kx_recovery_signedN.img of=/dev/mmcblk1p10 bs=1M conv=fsync` + 回读校验 + 写 misc BCB + reboot（原 `flash_recovery_onphone.sh` 思路）；注意别写错分区。

## 5. Arch Linux ARM rootfs（p49）

- 下载 ALARM generic aarch64 tarball（USTC 镜像），解包到本地 root 目录；写入 root 公钥、sshd host key、`systemd-networkd` 的 `10-usb0.network`、`serial-getty@ttyGS0`、`fstab`、hostname `osborn`。
- `mkfs.ext4 -L omamobile-root -d rootdir root.img 8G` → gzip → 通过 initramfs SSH 流式写入 `/dev/mmcblk1p49`（约 4 分钟）；首次进系统后 `resize2fs` 在线扩到 47 GiB。
- 首次配置：
  - 系统时钟可能是 1970（RTC 没电）→ `date -u -s "YYYY-MM-DD HH:MM:SS"`，否则 TLS 证书校验失败；
  - pacman 7.1 默认沙箱依赖 Landlock，内核没开 → `/etc/pacman.conf` 取消注释 `DisableSandboxFilesystem` / `DisableSandboxSyscalls`（或每次 `--disable-sandbox`）；
  - `pacman-key --init && pacman-key --populate archlinuxarm`；mirrorlist 换 USTC/NJU；
  - 加 omarchy / omamobile 仓库与 keyring（见 `docs/05` 之后的桌面安装或原项目笔记）。
- modules：`make INSTALL_MOD_PATH=modstage modules_install` → tar 推到 `/lib/modules/7.4.0-sdm660`（去掉 build/source 符号链接）→ `depmod`。

## 6. 变砖 / 卡死时的恢复

- **硬复位**：长按 **音量上 + 电源键约 20 秒**（冷重启；能清掉大部分异常硬件状态）。
- boot 验证失败 → ABL 自动退回 fastboot（18d1:d00d），可以 `fastboot oem reboot-edl` 再进 9008。
- 热重启后偶发卡死（尤其在相机推流异常之后）：硬复位可恢复。
- 若 initramfs 挂载 root 失败：dropbear shell 还能用（NCM 172.16.42.1），可 fsck / 修 rootfs / dd 重刷 recovery。
