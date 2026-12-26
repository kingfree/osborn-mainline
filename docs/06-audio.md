# 06 · 音频：听筒播放 + 内置麦克风（UCM2），外放 MAX98927 调研

## 声卡

`/proc/asound/cards`：`S2 [Smartisan Nut Pro 2]`，驱动名 `sdm660`（机器驱动 `snd-sm8250` 匹配 `qcom,sdm660-sndcard`）。

| PCM | 用途 |
| --- | --- |
| `hw:0,0` MultiMedia1 | 播放 + 录音（听筒/耳机/麦克风走这个） |
| `hw:0,1` MultiMedia2 | 播放 + 录音（UCM 里 Mic 用这个做 CapturePCM） |

DTS 里 BE 链路：`Internal MI2S Playback`（`LPI_MI2S_RX_0` → `pm660l_codec 0` + `lpass_codec 0`）、`Internal MI2S Capture`（`LPI_MI2S_TX_3` → `pm660l_codec 1` + `lpass_codec 1`），FE `MultiMedia1/2`。代码链路：

```
播放: MultiMedia1 -> LPI_MI2S_RX_0（内部 MI2S）-> msm8916-wcd-digital（AIF1 Playback -> I2S RX1 -> RX1 -> PDM_RX1）
      -> PM660L pm8916-wcd-analog（PDM_RX1 -> EAR PA（听筒）/ HPHL·HPHR PA（耳机））
录音: AMIC1 -> ADC1 -> PDM_TX -> 数字 codec LPASS_PDM_TX -> DEC1 MUX(ADC1) -> CIC1 MUX(AMIC) -> I2S TX1 -> AIF1 Capture -> LPI_MI2S_TX_3 -> MultiMedia2
```

## 手动验证（ALSA，不经过 PipeWire）

```sh
# 听筒播放
amixer -c0 cset "name='LPI_MI2S_RX_0 Audio Mixer MultiMedia1'" on
amixer -c0 cset "name='Digital RX1 MIX1 INP1'" RX1
amixer -c0 cset "name='EAR_S'" Switch
# 这时播放真正能出声（用户实测听到 440 Hz）：
speaker-test -D hw:0,0 -t sine -f 440 -c 2 -l 1

# 录音（MultiMedia1/2 都可）
amixer -c0 cset "name='MultiMedia1 Mixer LPI_MI2S_TX_3'" on
amixer -c0 cset "name='Digital DEC1 MUX'" ADC1
amixer -c0 cset "name='Digital CIC1 MUX'" AMIC
amixer -c0 cset "name='Digital TX1 Digital Volume'" 84
amixer -c0 cset "name='ADC1 Volume'" 8
arecord -D hw:0,0 -f S16_LE -r 48000 -c 1 -d 3 /tmp/mic.wav
```

DAPM 调试（很有用）：`mount -t debugfs debugfs /sys/kernel/debug`，看 `/sys/kernel/debug/asoc/Smartisan Nut Pro 2/*/dapm/<widget>` 的 On/Off 与上下游连接。

## UCM2（PipeWire/WirePlumber 默认 Sink + Source）

文件（`files/ucm2/`）：

- `/usr/share/alsa/ucm2/Qualcomm/sdm660-osborn/HiFi.conf`
- `/usr/share/alsa/ucm2/conf.d/sdm660/sdm660.conf`（驱动名 `sdm660` 匹配）与 `conf.d/S2/S2.conf`（卡 id `S2`，内容相同）

设计：Verb HiFi 的 EnableSequence 负责 FE→BE 混音（`LPI_MI2S_RX_0 Audio Mixer MultiMedia1=1`）和 Digital RX1 路由/音量；设备：

- **Earpiece**（priority 200，默认）：`PlaybackPCM "hw:${CardId},0"`，EnableSequence `EAR_S=Switch`，Disable 复位。
- **Headphones**（priority 150）：`HPHL=Switch`、`HPHR=Switch`。
- **Mic**（priority 200）：`CapturePCM "hw:${CardId},1"`、`CaptureChannels 1`、`CaptureRate 48000`；EnableSequence 设 `MultiMedia2 Mixer LPI_MI2S_TX_3=1`、`Digital DEC1 MUX=ADC1`、`Digital CIC1 MUX=AMIC`、`Digital TX1 Digital Volume=84`、`Digital TX1 HPF Switch=on`、`ADC1 Volume=6`。

应用：`cp` 到上面路径，然后：

```sh
runuser -u osborn -- env XDG_RUNTIME_DIR=/run/user/1001 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus \
  systemctl --user restart wireplumber
runuser -u osborn -- env XDG_RUNTIME_DIR=/run/user/1001 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1001/bus wpctl status
# 应显示: Sink 内置音频 Earpiece playback + Source 内置音频 Built-in microphone
```

实测：`pw-play /tmp/tone.wav` rc=0 且 UCM 生效（603=on / 52=1 / 53=0）；`pw-cat --record` 录到真实信号（rms≈1600）。

### 踩坑

1. **Syntax**：UCM 顶层文件必须 `Syntax 4` + `SectionUseCase."HiFi" { File ... Comment "Default" }` + `Include.card-init.File "/lib/card-init.conf"` + `Include.ctl-remap.File "/lib/ctl-remap.conf"`；用 Syntax 3 或缺 Include → WirePlumber 报 `Failed to get the verb HiFi` / `No UCM verb is valid`，退回 `stereo-fallback`（没有 UCM 路由，播放报 `no backend DAIs enabled for MultiMedia1`）。
2. **EnableSequence 里不能 cset 不存在的 control**（如 `RX_BIAS` 是 DAPM supply 不是 mixer control）：整个 verb 初始化失败，同样报 `Failed to get the verb HiFi`。
3. **Mic 的 CapturePCM 不要和播放共用 hw:${CardId},0**：共用时 WirePlumber 什么节点都不建；改用 `hw:${CardId},1`（MultiMedia2）后 Sink+Source 都出现。
4. `alsaucm -c hw:0 dump text` 可验证配置解析；不要用 `get _verbs` 误判（`list _verbs` 才是列表命令）。
5. 调试期手动设置的 amixer 值会残留；重启后由 UCM 接管。

## 外放扬声器（未接通，但接线已查清）

- 功放是 I²C2 0x3a 的 **MAX98927**（reset GPIO43，版本 0x42）；主线 `sound/soc/codecs/max98927.c` 已存在，但内核 config 未开 `CONFIG_SND_SOC_MAX98927`。
- **锤子官方内核源码**（`U3ProKernel` `arch/arm/boot/dts/qcom/oscar-audio.dtsi` / `sound/soc/msm/sdm660-internal.c` ~2692-2720）确认：MAX98927 接在 **SECONDARY MI2S**（DAI `LPASS_BE_SEC_MI2S_RX` / `"Secondary MI2S Playback"` / `msm-dai-q6-mi2s.1`），引脚 **GPIO24 SCK、GPIO25 WS、GPIO26 SD0、GPIO27 SD1**（function `sec_mi2s`），rx-lines=<1>；48 kHz / S16_LE / 2ch；reset 低脉冲；`interleave_mode=0`。
- 主线机器驱动 `sm8250.c` 已支持 `SECONDARY_MI2S_RX`（IBIT 时钟 1.536 MHz，I2S NB_NF）；`pinctrl-sdm660.c` 有 gpio24–27 的 `sec_mi2s` function。**只需要改 DTS + 开模块**：
  1. `&q6afedai` 增加 `dai@12 { reg = <SECONDARY_MI2S_RX>; qcom,sd-lines = <0>; }`（宏在 `qcom,q6dsp-lpass-ports.h`，值 18）；
  2. 加 `sec_mi2s` pinctrl（gpio24–27，function `sec_mi2s`）并加入 `&sound pinctrl-0`；
  3. `&sound` 增加 `sec-mi2s-dai-link`：cpu `<&q6afedai SECONDARY_MI2S_RX>`、platform `<&q6routing>`、codec `<&speaker_amp>`；
  4. 把 `speaker_amp` 节点 `interleave_mode = <0>`；开 `CONFIG_SND_SOC_MAX98927=m` 编译安装 `snd-soc-max98927.ko`；
  5. UCM 加 Speaker 设备：`cset "name='SEC_MI2S_RX Audio Mixer MultiMedia1'" 1`、`PlaybackPCM "hw:${CardId},0"`（以及 MAX98927 音量控件）。
- 详见 `research/speaker-max98927.md`（含完整 DTS diff、上游先例、失败排查清单）。改 DTB 需重新签名并刷 recovery（有风险，所以本次未做）。

## 其它

- ADSP 已自动 running（`adsp.mbn`）；`cdsp` 仍 offline（加载 -22，未修）。
