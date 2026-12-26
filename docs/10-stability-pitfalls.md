# 10 · 稳定性观察与常见坑

> 整机硬卡死的全面调研、根因排序、日志采集手段（watchdog/NMI、ramoops、USB ACM console）与压测实验见 `research/kernel-hang-research.md`。

## 卡死现象与硬复位

本次遇到过多次「手机失联」：

| 现象 | 触发/上下文 | 处理 |
| --- | --- | --- |
| 能 ping 通（TTL 64），但 22 端口 connection refused / 2323 refused | 相机推流（VFE sof timeout + oops）之后热重启；或某次 fcitx5/squeekboard 测试后；或首次刷相机 DTB 后 | **硬复位**：长按「音量上 + 电源键」约 20 秒 |
| ping 100% 丢包、串口无输出 | 相机推流后；手机上首次启动 OpenCode 后台服务后 | 同上硬复位 |
| 能 ping 通但 SSH banner 超时 | 早期 Wi‑Fi 老 `firmware-5.bin` 扫描导致 soft lockup | 已由 firmware-5 特性位修复 |

注意：
- 硬复位是冷重启，能恢复；**热重启**在相机异常后有时仍卡住。
- 硬复位后若 Windows 侧 SSH 报 `No route to host`，先清 ARP（见 `docs/03`）。
- 硬复位后检查 OpenCode 二进制 sha256（曾损坏）以及 pacman 是否有残留 `/var/lib/pacman/db.lck`（没有 pacman 进程时删掉）。

## 一般踩坑清单

1. **不要把 `/tmp` 当持久存储（WSL 侧）**：WSL 的 `/tmp` 会被清空；SSH key 放 `~/.ssh/osborn_key`，产物放 Windows 侧。
2. **不要 `pkill -f <字符串>`**：会匹配到 SSH 命令行自身导致断连；用 `pkill -x <comm>`。
3. **SSH 到手机用 `runuser -u osborn` 时先 `cd /home/osborn`**：否则 cwd 是 `/root`（osborn 不可读），foot/opencode 都会报错（`error loading current directory`）。
4. **pacman**：手机内核无 Landlock → `/etc/pacman.conf` 必须禁 sandbox（`DisableSandboxFilesystem`/`DisableSandboxSyscalls`）；RTC 时间错误会导致 TLS 失败 → `date -u -s`；中断安装造成 db 锁/半包 → 删 `db.lck` 与不完整 `local/<pkg>` 后 `--overwrite '*'` 重装。
5. **别直接刷 boot**：ABL 验证 boot 签名；失败回退 fastboot 可以救，但别依赖。所有自定义都走 recovery 分区 + misc BCB。
6. **recovery 更新前回读校验**：`dd` 写 p10 后必须回读 SHA256；misc BCB 写 offset 0 `boot-recovery` + offset 64 `recovery\n`。
7. **相机**：没有解决 no‑SOF 前别连续推流；每次只做一次短 timeout 尝试；测试完确认 SSH 还在。
8. **squeekboard/fcitx5**：见 `docs/05` 的输入法槽冲突；不要同时指望 squeekboard 触屏拼音。
9. **DTS 改动**：`gpio-reserved-ranges = <0 4>,<8 4>`、`memory` 节点名、`ramoops`、`reboot-mode@65c` 是能启动的前提。
10. **`wlanmdsp`**：不要换成 linux‑firmware 的新版（`WLAN.HL.2.0` 与老 modem 不兼容，不起 wlfw），保持原厂 c2‑00350 + 自制 board‑2 + 改好的 firmware‑5。
