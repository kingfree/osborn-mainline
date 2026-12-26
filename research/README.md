# research/ — 联网调研报告（2026-12-26）

| 文件 | 主题 |
| --- | --- |
| `speaker-max98927.md` | 外放扬声器：锤子原厂内核源码里的 MAX98927 接线（SECONDARY MI2S，GPIO24–27）、主线 `sm8250.c`/`pinctrl-sdm660.c` 支持、完整 DTS diff 提案、UCM 控件、排障清单 |
| `camera-vfe-sof.md` | 相机：sdm660-mainline PR #270 的 CAMSS 修复系列、VFE no-SOF 假设排序（TOP GDSC、ISPIF reset、CSIPHY 频率、CSID 映射、稳压器）、下游 osborn 相机接线 |
| `camera-bringup-plan.md` | 相机下一步操作计划（Stage 0–3：推模块、全分辨率测试、手动 raw 抓帧、instrumented module） |
| `oscar-camera.dtsi` | 锤子原厂内核源码里的 osborn 相机 DTS 片段（参考；GPL-2.0，版权归原作者） |
| `bluetooth-wcn3990.md` | 蓝牙：WCN3990 固件匹配、OmaMobile/Omarchy 蓝牙配置（bluez-utils/bluez-tools、bt-agent 条件、A2DP 配置、已知 issue） |
| `wifi-fix.md` | Wi‑Fi 扫描崩溃修复（firmware-5.bin 特性位） |

这些报告由子任务通过 GitHub API / raw 文件 / 仓库源码检索得到，文中链接可能随时间失效，以链接到的上游源码为准。
