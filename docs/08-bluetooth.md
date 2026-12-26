# 08 · 蓝牙（WCN3990 / QCA UART）

## 现状

- **内核/控制器侧正常**（dmesg）：
  ```
  Bluetooth: hci0: setting up wcn399x
  Bluetooth: hci0: QCA SOC Version :0x40020140  ROM 0x201  Patch 0x1
  Bluetooth: hci0: QCA Downloading qca/crbtfw21.tlv / crnv21.bin
  Bluetooth: hci0: QCA setup on UART is completed
  Bluetooth: hci0: AOSP extensions version v0.96
  ```
  `rfkill list` 有 `hci0`（未屏蔽）；`/sys/class/bluetooth/hci0` 存在。
- 已安装并启用：`bluez 5.88-1`、`bluez-libs`、`bluez-utils`（提供 `bluetoothctl` / `btmgmt` / `btmon`）、`bluez-tools`（`bt-agent`）；`systemctl enable --now bluetooth.service`（`bluetoothd` 运行，日志 `Bluetooth management interface 1.23 initialized`）。
- **问题**：`bluetoothctl list` 为空、`btmgmt info` 显示 `Index list with 0 items` / `Reading hci0 info failed with status 0x11 (Invalid Index)`、`bluetoothctl power on` 报 `No default controller available`；WirePlumber 之前也报 `BlueZ system service is not available`（当时 bluez 没装）。`/sys/class/bluetooth/hci0` 下只有 `device power reset rfkill0 subsystem uevent`（没有 address/type 等属性），而内核日志显示 hci0 下载固件成功——需要继续排查为何 mgmt 没有注册控制器（可能 hci_uart 初始化后设备被注销 / 寄存器属性缺失 / 需重启或重载 `hci_uart` `qca` 模块）。

## 计划步骤（来自 research/bluetooth-wcn3990.md）

```sh
pacman -S --needed bluez bluez-libs bluez-utils bluez-tools
systemctl enable --now bluetooth.service
rfkill list bluetooth
bluetoothctl show           # 期望 Powered: yes（BlueZ >=5.65 默认 AutoEnable=true）
systemctl --user restart wireplumber
```

- **不要**创建 `~/.config/omamobile/bt-agent`：Omarchy 的 auto-accept `bt-agent.service` 在手机上被 OmaMobile 故意用 `ConditionPathExists=%h/.config/omamobile/bt-agent` 禁用（配对请求应由 OmaMobile 面板 UI 处理）；`omamobile-bt-agent` / `omarchy-bluetooth-power` 依赖 `bluetoothctl`（现已安装）。
- A2DP：Omarchy 的 `~/.config/wireplumber/wireplumber.conf.d/bluetooth-a2dp-autoconnect.conf` 已有 `bluez5.auto-connect=[a2dp_sink a2dp_source]`；若耳机连上掉线，用 `bluez5.roles=[a2dp_sink a2dp_source]`（OmaMobile issue #1424）。
- 若 `bluetoothctl show` 显示占位 MAC：用 `btmgmt power off / public-addr / power on`。
- 当前卡点排查看：`dmesg | grep -i hci`、`ls -la /sys/class/bluetooth/hci0/`、`btmgmt --index 0 info`、`systemctl restart bluetooth`，必要时重载 `hci_uart` 或重启验证是否 hci0 在启动早期就注册成功。

完整调研与证据链接见 `research/bluetooth-wcn3990.md`。
