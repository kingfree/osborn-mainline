# 03 · USB 网络、主机侧配置与代理

## 拓扑

```
手机 usb0 172.16.42.1/24  <── USB CDC NCM ──>  Windows 「以太网 2」(UsbNcm Host Device, ifIndex 63) 172.16.42.2/24
                                                     └─ 可选：node phone_proxy.js 监听 172.16.42.2:3128（HTTP CONNECT）
```

- Windows 网卡设静态 IP `172.16.42.2/24`（不要设网关）。USB 串口 `COM5` 是手机的 `ttyGS0`（systemd serial-getty，root 可登录）。
- WSL 里 SSH：`ssh -i ~/.ssh/osborn_key root@172.16.42.1`。
- **手机重启后连不上**：先在 Windows 清 ARP：`powershell -NoProfile -Command "Remove-NetNeighbor -InterfaceIndex 63 -AddressFamily IPv4 -ErrorAction SilentlyContinue"`，再 ping / SSH。
- **USB 设备异常**（设备管理器 `0000:0002` 描述符请求失败）：拔插数据线；不行硬复位（音量上+电源 20 s）。

## 主机代理（手机经 USB 上网）

主机侧跑 `scripts/phone_proxy.js`（Node，监听 `172.16.42.2:3128`，支持 HTTP CONNECT），手机：

```sh
export http_proxy=http://172.16.42.2:3128 https_proxy=http://172.16.42.2:3128
```

pacman/curl/git 走代理即可（DNS 由代理解析）。`phone_proxy.js` 是通用透明代理，主机自己的网络环境决定它能不能出墙。

## WSL 注意事项

- 从 git‑bash 调 `wsl.exe` 一律加 `MSYS_NO_PATHCONV=1`。
- **WSL 的 /tmp 会被清空**（本次遇到两次）：SSH 私钥放 `~/.ssh/osborn_key`，大文件/产物放 Windows 侧（`/mnt/c/...`）。
- 大包下载：WSL 里下载更快（如 OpenCode 的 265 MB aarch64 二进制），下载后 `scp` 经 USB NCM 推到手机（~8 s）。
- 主机名/进程注意事项：不要用 `pkill -f <string>`（会匹配到 SSH 命令行自身），用 `pkill -x <comm>`。
