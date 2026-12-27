# 调研：坚果 Pro 2 (osborn) 刷回“简单安卓系统”的可行方案

日期：2026-12-27。前提：放弃主线 Linux 桌面（卡死问题未解），把手机当安卓手机用，希望系统简洁干净。

## 0. 设备与当前分区状态

- Smartisan Nut Pro 2（OS105，代号 osborn / U3 Pro，SDM660，Adreno 512，4/6GB RAM，32–256GB UFS），出厂 Android 7.1.1（Smartisan OS）。
- Bootloader 已解锁（cmdline `verifiedbootstate=yellow`，devinfo 已改）；可经 fastboot 或 EDL 写入镜像。
- GPT 分区布局未变（无 vendor/product 分区，Android 7.1 时代布局）：
  - p10 recovery（现为自签主线 recovery 镜像）
  - p36 misc（现为 boot-recovery BCB）
  - p42 vbmeta，p43 system (3584 MiB，已被工程测试覆盖写坏)，p44 cache (256 MiB，已清空)
  - p47 klogdump、p48 ramdump、p49 userdata (48 GiB，现为 Arch rootfs)
  - modem/firmware/vendor 类小分区 (p1–p42 中其余) 未动。
- 已备份到手机 `/root/backup-20261227/`（p10 内核镜像、configs.tgz、info.txt、7.4.0-sdm660 模块树）与主机
  `kernel-fix/backup/phone-20261227/`（configs.tgz、info.txt、sha256）。
- 结论：回安卓至少需要重刷 system（以及 cache/userdata 清理），recovery 换成 TWRP。

## 1. 方案对比

| 方案 | 内容 | 可行性 | 工作量/风险 |
| --- | --- | --- | --- |
| A. 原厂 Smartisan OS | 刷回官方 Smartisan OS | **缺固件包**：官网只剩商店页，官方下载域名不可达；公开可访问渠道没找到完整包 | 低（若找到包）；需另找网盘/论坛资源；版本停在 Android 7/8，安全补丁很旧，且 Smartisan OS 功能多不算“简单” |
| B. MoKee MK90（Android 10）自编 | MoKee 开源项目 `MoKee/android` manifest 分支 `mkq-mr1`（Android 10）；osborn 完整仓：`MoKee/android_device_smartisan_osborn` (mkq)、`MoKee/android_device_smartisan_sdm660-common` (mkq)、`MoKee/android_vendor_smartisan_osborn` (mkq，含厂商 blobs)、`MoKee/android_kernel_smartisan_sdm660` (mkq)；xingrz 分支 `xingrz/android_device_smartisan_osborn` 还有 lineage-16.0/17.0 | **可行，资料齐全**；源码同步约 60–90 GB，WSL 有 920 GB 空闲；编译约 1–3 小时（24 核） | 中：需要配 Android 10 构建环境（Python2/3、jdk、repo、大量依赖）、自签 key、可能踩老 AOSP 在现代系统的构建坑 |
| C. LineageOS 17.1 自编 | LineageOS 17.1 manifest + xingrz `android_device_smartisan_osborn` 的 `lineage-17.0` 分支（含 lineage_osborn.mk）+ 公共 tree/vendor/kernel（借 MoKee mkq 分支） | 可行但需拼装更多（vendor 分支只有 lineage-16.0/mkp/mkq，需试配） | 中高 |
| D. 现成第三方 ROM zip / GSI | 找别人编译好的 osborn 包或 GSI | **没找到**：MoKee 官方下载站 (download.mokeedev.com) 已下线；GitHub 上只有 odin（坚果 Pro 1）的 LineageOS 20/PixelExperience 10，没有 osborn；XDA/4pda 有 Cloudflare 反爬，需人工/浏览器检索 | 低（找到就简单）；设备无 Treble vendor 分区，GSI 不能直接套 |
| E. TWRP（必需前置） | `xingrz/android_device_smartisan_osborn-twrp`（android-7.1/8.1）或 device tree 的 `twrp/android-10` 分支，用 TWRP minimal manifest 编译 TWRP.img | 可行；也可继续找现成 TWRP 镜像（同上，搜索受限） | 低–中：约 20 GB 源码，30–60 分钟 |

## 2. 推荐路线

1. **首选 B（自编 MoKee MK90 / Android 10）**：资料最完整（device/common/vendor/kernel 四件套均有 Android 10 分支），AOSP 风格、无 Google 全家桶、无广告；可再选精简 GApps（MindTheGapps）或不装 GApps。
2. 同时 **编译 TWRP**（或找到现成 TWRP.img），用 fastboot/EDL 把 TWRP 刷到 p10；清 data/cache/system；TWRP sideload 刷入 ROM zip。
3. 若想更轻：可用 `mkp`（Android 9 Pie）分支同样方式自编，老设备更省资源；只差 Android 10 的少量新特性。
4. A 原厂仅作备选：如能在网盘/4pda 找到 Smartisan OS 完整包，可 EDL 整包回刷；否则不用等它。
5. D（现成包）如果人工浏览论坛找到 osborn 的 MoKee/Lineage zip 会是最省事，但目前检索手段受限，不作为主路径。

## 3. 刷机通道（现有工具可直接复用）

- 当前系统仍在主线 Linux 时：可 `dd` 写 p10 recovery（如 TWRP.img）+ 写 misc BCB（参考 `scripts/fh_flash_recovery.py`/`docs/01`）。
- 或进 EDL (9008)：`kernel-fix/edl_flash_kernel.py` 已有完整 Sahara(含 0x12 READ_DATA64)→Firehose(`ZLPAwareHost=0`) 实现，可改造成通用分区刷写。
- 或进 fastboot：主线里清零 p10 头 4 KiB 后 `reboot -f`，ABL 验签失败进 fastboot 18d1:d00d。
- 注意：p43 system、p44 cache 已被测试写坏/清空，必须完整刷 system；p49 userdata 被 Arch 占用，刷安卓前需清掉重建文件系统。

## 4. 关键参考仓库

- MoKee 清单：https://github.com/MoKee/android （分支 mkq / mkq-mr1，Android 10）
- 设备树：https://github.com/MoKee/android_device_smartisan_osborn （mkq）、https://github.com/MoKee/android_device_smartisan_sdm660-common （mkq）
- 厂商 blobs：https://github.com/MoKee/android_vendor_smartisan_osborn （mkq）
- 内核：https://github.com/MoKee/android_kernel_smartisan_sdm660 （mkq）；xingrz fork 有 mkq-legacy、stock/U3ProKernel 等分支
- Lineage 分支：https://github.com/xingrz/android_device_smartisan_osborn （lineage-16.0 / lineage-17.0）、vendor lineage-16.0/mkp/mkq
- TWRP：https://github.com/xingrz/android_device_smartisan_osborn-twrp （android-7.1 / android-8.1）、device tree 的 twrp/* 分支；另见 DeclanShao / anrui-dev / cokeenet 的 twrp_device_smartisan_osborn
- 对照参考（坚果 Pro 1，odin）：https://github.com/neohob/smartisan-odin-lineage20 （LineageOS 20 设备树 + 构建脚本）、https://github.com/YuNaiAFK/Smartisan-Nut-Pro_odin-Pixel-Experience10-rom
