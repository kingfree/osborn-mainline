# scripts/ — 参考实现（路径/密钥需按自己环境调整）

| 文件 | 作用 | 前置依赖 |
| --- | --- | --- |
| `sign_recovery.py` | 把 `Image`（gzip）+ DTB + `initramfs-persist.cpio.gz` 打成 Android boot v0 并用 AOSP testkey 做 AVB BootSignature，输出 64 MiB 自签 recovery 镜像 | 需要自己的 AOSP testkey（`/tmp/keys/testkey.pem`、`testkey.x509.der`，仓库不含）；脚本内路径按实际改 |
| `mk_persist_init.py` / `persist-initramfs/` | 生成/构建持久 initramfs：`init`（NCM+ACM gadget、dropbear、挂 p49 → switch_root）、`build-initramfs.sh`、`fetch-alpine.py`、`physmem.c`、`reboot-*`、`save-log` | 需 busybox/dropbear（Alpine 包）与 cpio/gzip；`authorized_keys` 自备（公钥） |
| `fh_lib.py` / `fh_flash_recovery.py` | 9008 EDL firehose 读写（Sahara 由 bkerler/edl 或自带上传流程完成）：`FH` 类 drain/configure/read/program；后者写 recovery（LBA 524288）与 misc BCB（LBA 1515544）并回读校验 | `pyusb`；bkerler/Loaders 的匹配 loader（PK hash `7e425bcb25364725…` → `sdm660_peek_7e42.bin`）；WSL 里 usbipd 把 `05c6:9008` attach 进来且移除 `qcserial` |
| `mk_board2.py` | 用原厂 `bdwlan.bin` 生成 ath10k `board-2.bin` | 需先从自己手机 modem 分区提取 `bdwlan.bin`（脚本内路径改） |
| `build_daemons.sh` / `setup_wifi_services.sh` / `mk_wifi_init.sh` | 在手机上编译/安装 QRTR 用户态（qrtr/rmtfs/pd-mapper/tqftpserv/diag-router）、生成 systemd units 与 `osborn-wifi-init` | 手机上需 gcc/make；systemd units 也可直接用 `files/systemd/` 与 `files/bin/` |
| `phone_proxy.js` | 主机侧 Node HTTP CONNECT/转发代理，监听 `172.16.42.2:3128` | Node.js |

注意：
- 这些脚本来自实际调试过程，含原环境的绝对路径（`/mnt/c/…`、`/tmp/osborn_key` 等），**复制后请自行调整**。
- `fh_flash_recovery.py` 的 loader 上传/识别依赖 bkerler 的 `edl` 工具链；没有 loader 时不要尝试写分区。
