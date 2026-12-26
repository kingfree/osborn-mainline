# Smartisan Nut Pro 2 (osborn) loudspeaker on mainline 7.4.0-sdm660 — research findings

Scope: online research only (no phone or kernel tree was modified). Date: 2026-12-26.

## TL;DR

Stock Smartisan kernel drives the MAX98927 from **SECONDARY MI2S** (LPASS AFE port `SECONDARY_MI2S_RX` / downstream `msm-dai-q6-mi2s.1` / `LPASS_BE_SEC_MI2S_RX`), using **TLMM GPIO24 (SCK), GPIO25 (WS), GPIO26 (SD0), GPIO27 (SD1)** in function `sec_mi2s`, with RX on SD0, 48 kHz / S16_LE / 2ch, I_BIT clock 1.536 MHz, and the MAX98927 as DAI `max98927-aif1` on that link. It is **not** PRIMARY MI2S. The TODO comment in the current osborn DTS suggesting `PRIMARY_MI2S_RX` is wrong for this board.

Mainline `sound/soc/qcom/sm8250.c` **already supports** `SECONDARY_MI2S_RX` (sets `Q6AFE_LPASS_CLK_ID_SEC_MI2S_IBIT` at 1,536,000 Hz, format I2S / NB_NF / codec consumer) and its BE fixup already forces 48000 Hz / 2ch / S16_LE. So **no machine-driver change is required** — only DTS (dai link + pinctrl + q6afedai child), `CONFIG_SND_SOC_MAX98927=m`, and UCM/mixer setup.

## 1. Smartisan downstream source (exact wiring)

Repo: https://github.com/SmartisanTech/SmartisanOS_Kernel_Source, branch **U3ProKernel** (the only branch containing osborn DTS files; the DTS directory is `arch/arm/boot/dts/qcom/`).

Relevant files:
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/arch/arm/boot/dts/qcom/osborn-sdm660-qrd.dts — includes `oscar-audio.dtsi`.
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/arch/arm/boot/dts/qcom/oscar-audio.dtsi
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/arch/arm/boot/dts/qcom/msm-audio.dtsi
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/sound/soc/msm/sdm660-internal.c
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/sound/soc/msm/sdm660-common.c
- https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/sound/soc/codecs/max98927.c

### oscar-audio.dtsi (verbatim excerpts)

```dts
&i2c_2 {
	status = "okay";

	max98927_codec: max98927@3a {
		compatible = "maxim,max98927L";
		status = "okay";
		reg = <0x3a>;
		mono_stereo_mode = <0>;
		interleave_mode = <0>;
		maxim,98927-reset-gpio = <&tlmm 43 0>;
	};
};
...
&tlmm {
	sec_mi2s { ... "gpio24", "gpio25"; function = "sec_mi2s"; ... };
	sec_mi2s_sd0 { ... "gpio26"; function = "sec_mi2s"; ... };
	sec_mi2s_sd1 { ... "gpio27"; function = "sec_mi2s"; ... };
};

&dai_mi2s1 {
	qcom,msm-mi2s-rx-lines = <1>; /* SD0 line for playback */
	qcom,msm-mi2s-tx-lines = <2>; /* SD1 line for recording */

	pinctrl-names = "default", "sleep";
	pinctrl-0 = <&sec_mi2s_active &sec_mi2s_sd0_active &sec_mi2s_sd1_active>;
	pinctrl-1 = <&sec_mi2s_sleep &sec_mi2s_sd0_sleep &sec_mi2s_sd1_sleep>;
};
```

Active pin config in stock: `drive-strength = <8>; bias-disable; output-high` for gpio24/25, `drive-strength = <8>; bias-disable;` for gpio26/27; sleep: 2 mA, pull-down (input-enable on 24/25).

`msm-audio.dtsi` maps `dai_mi2s1` = `qcom,msm-dai-q6-mi2s-sec`, `qcom,msm-dai-q6-mi2s-dev-id = <1>` (Secondary MI2S). `dai_mi2s1` defaults rx-lines 1, tx-lines 0.

### Machine driver DAI links (sdm660-internal.c lines ~2692-2720)

```c
{
	.name = LPASS_BE_SEC_MI2S_RX,
	.stream_name = "Secondary MI2S Playback",
	.cpu_dai_name = "msm-dai-q6-mi2s.1",
	.platform_name = "msm-pcm-routing",
	.codec_name = "max98927-codec",
	.codec_dai_name = "max98927-aif1",
	.no_pcm = 1,
	.dpcm_playback = 1,
	.be_id = MSM_BACKEND_DAI_SECONDARY_MI2S_RX,
	...
},
{
	.name = LPASS_BE_SEC_MI2S_TX,
	.stream_name = "Secondary MI2S Capture",
	.cpu_dai_name = "msm-dai-q6-mi2s.1",
	.codec_name = "max98927-codec",
	.codec_dai_name = "max98927-aif1",
	...
	.be_id = MSM_BACKEND_DAI_SECONDARY_MI2S_TX,
},
```

`sdm660-common.c` defaults: `mi2s_rx_cfg[SEC_MI2S] = {SAMPLING_RATE_48KHZ, SNDRV_PCM_FORMAT_S16_LE, 2}`, `mi2s_tx_cfg[SEC_MI2S] = {..., 2}`; `mi2s_clk[SEC_MI2S]` uses `Q6AFE_LPASS_CLK_ID_SEC_MI2S_IBIT` with `Q6AFE_LPASS_IBIT_CLK_1_P536_MHZ` (1.536 MHz). That matches mainline `sm8250.c` exactly.

Downstream MAX98927 driver notes: compatible `maxim,max98927L`; reset sequence drives GPIO43 low 10 ms then high 5 ms (active-low pulse, same as mainline `GPIO_ACTIVE_LOW` + `GPIOD_OUT_HIGH` then release); stock DT sets `mono_stereo_mode = <0>`, `interleave_mode = <0>`.

## 2. Mainline side (local tree, read-only inspection)

Tree: `/home/mei/osborn-build/linux`; DTS `arch/arm64/boot/dts/qcom/sdm660-smartisan-osborn.dts`.

- `sound/soc/qcom/sm8250.c`: `sm8250_snd_startup()` has a case for `SECONDARY_MI2S_RX`: `codec_dai_fmt |= SND_SOC_DAIFMT_NB_NF | SND_SOC_DAIFMT_I2S;` (with `SND_SOC_DAIFMT_BC_FC`), `snd_soc_dai_set_sysclk(cpu_dai, Q6AFE_LPASS_CLK_ID_SEC_MI2S_IBIT, MI2S_BCLK_RATE /*1536000*/, SNDRV_PCM_STREAM_PLAYBACK)`, then sets CPU fmt BP_FP and codec fmt. `sm8250_be_hw_params_fixup()` forces rate 48000, channels 2, S16_LE. There is **no** `SECONDARY_MI2S_TX` case in mainline `sm8250_snd_startup()` (only RX cases), so wire playback only.
- `sound/soc/codecs/max98927.c`: compatible `maxim,max98927`; DAI `max98927-aif1`, playback stream `HiFi Playback`; accepts S16_LE/S24/S32 and computes BCLK/LRCLK ratio = channels * sample width; `bclk_sel_table` supports 32 (2ch x 16-bit = 32), so the forced 48 kHz/2ch/S16_LE works. Supports CBC_CFC (codec consumer), I2S, NB_NF. No regulator/supply requests. Reads `reset-gpios` via `devm_gpiod_get_optional(..., "reset", GPIOD_OUT_HIGH)`, then drives it 0 (release) and waits 5-6 ms; `GPIO_ACTIVE_LOW` is correct. Parses `interleave_mode` (legacy) / `maxim,interleave-mode`, `vmon-slot-no`, `imon-slot-no`.
- Controls exposed by max98927: `Speaker Volume` (0..6, +3..+21 dB in 3 dB steps; probe default 5 = +18 dB), `Digital Volume` (probe default reg 0x36 = 0x38), `Amp DSP Switch`, `Ramp Switch`, `DRE Switch`, `Volume Location Switch`, `Boost Output Voltage`, `Current Limit`; DAPM: `DAI Sel Mux` (Left/Right/LeftRight; probe writes R0025=0x80 so default is LeftRight), DAC `Amp Enable` (stream `HiFi Playback`), output `BE_OUT`, `VI Sense Switch`. `Amp Enable` (AMP_EN + GLOBAL_EN) is powered automatically via DAPM when the BE link runs.
- `drivers/pinctrl/qcom/pinctrl-sdm660.c`: function `sec_mi2s` exists on gpio24, gpio25, gpio26, gpio27 (and gpio62); there is **no** `sec_mi2s_ws` function — all four pins use `function = "sec_mi2s"`. This matches the downstream pin groups.
- `sound/soc/qcom/qdsp6/q6afe-dai.c`: route `{"Secondary MI2S Playback", NULL, "SEC_MI2S_RX"}`; MI2S DAIs parse `qcom,sd-lines` (line ~1093). `q6afe.c` port map has `[SECONDARY_MI2S_RX] = { AFE_PORT_ID_SECONDARY_MI2S_RX /*0x1002*/, ... }`; `q6afe_i2s_port_prepare()` rejects an empty sd line mask ("no line is assigned"), so the `q6afedai` child node with `qcom,sd-lines = <0>` is mandatory.
- `sound/soc/qcom/qdsp6/q6routing.c`: mixer widget `SEC_MI2S_RX Audio Mixer` with per-FE kcontrols `MultiMedia1`..`MultiMedia8`, exposed as **`SEC_MI2S_RX Audio Mixer MultiMedia1`**; DAPM route `{"SEC_MI2S_RX Audio Mixer", "MultiMedia1", "MM_DL1"}` and `{"SEC_MI2S_RX", NULL, "SEC_MI2S_RX Audio Mixer"}`.
- `sound/soc/qcom/common.c` (`qcom_snd_parse_of`): any child of `&sound` with cpu + platform + codec becomes a DPCM BE (`no_pcm = 1`, `ignore_suspend`, `nonatomic`, `stream_name = link-name`).
- Codec-to-CPU DAPM linking is automatic (`snd_soc_dapm_new_dai_widgets` uses DAI stream names: CPU `Secondary MI2S Playback` <-> codec `HiFi Playback`). No extra `audio-routing` entry is needed for MAX98927 (same as OnePlus 6 mainline, `sdm845-oneplus-enchilada.dts`).

Current local DTS: `speaker_amp` exists at `&blsp_i2c2` with `compatible = "maxim,max98927"`, `interleave_mode = <1>`, reset GPIO 43 active-low, `#sound-dai-cells = <0>`, already probes. No other user of GPIO24-27 in the local DTS.

## 3. Mainline precedents (other sdm660 / max98927 boards)

- `sdm636-xiaomi-tulip.dts` (local tree): same `qcom,sdm660-sndcard` / `sm8250.c`; uses TAS2557 on PRIMARY MI2S as template for an external amp on sdm660:
  - `&q6afedai { dai@16 { reg = <PRIMARY_MI2S_RX>; qcom,sd-lines = <0>; }; ... };`
  - sound `pinctrl-0 = <&cdc_pdm_default>, <&cdc_dmic_default>, <&pri_mi2s_active>;`
  - `pri-mi2s-dai-link { link-name = "Primary MI2S Playback"; cpu { sound-dai = <&q6afedai PRIMARY_MI2S_RX>; }; platform { sound-dai = <&q6routing>; }; codec { sound-dai = <&tas2557>; }; };`
  - `pri_mi2s_active` subnodes: gpio12 `pri_mi2s` sck, gpio13 `pri_mi2s_ws` ws, gpio14/15 `pri_mi2s` data, drive-strength 8, bias-disable.
- `sdm660-xiaomi-jasmine.dts` (local tree): identical PRIMARY MI2S + TAS2557 pattern (`dai@16 { reg = <PRIMARY_MI2S_RX>; qcom,sd-lines = <0>; }`, `pri_mi2s_active` on gpio12-15, `link-name = "Primary MI2S Playback"`). Note: these boards use **primary**; osborn's stock wiring is **secondary** (gpio24-27), so use the same pattern with `SECONDARY_MI2S_RX` and `sec_mi2s`.
- sdm660-mainline/linux branch `setotau/qcom-sdm660-7.1.y-clover-tas2557-speakers`: `sdm660-xiaomi-clover-common.dtsi` uses the same primary MI2S + dual TAS2557 link; `sm8250.c` on that branch still contains the identical `SECONDARY_MI2S_RX` startup case. Branches `m0rf30/qcom-sdm660-7.2.y-tas2557-v4`, `fakio/payton-codec`, `setotau/qcom-sdm660-7.0.y-flamingradian-upstream-sound-test` have the same `sm8250.c` support for `SECONDARY_MI2S_RX`.
- MAX98927 mainline DTS examples: `msm8953-xiaomi-daisy.dts` / `msm8953-xiaomi-tissot.dts` (`compatible = "maxim,max98927"`, `reset-gpios`, `vmon-slot-no/imon-slot-no`, optional `maxim,interleave-mode`, `#sound-dai-cells = <0>`); `sdm845-oneplus-enchilada.dts` wires it to a MI2S BE link (`speaker_playback_dai`, link-name "Speaker Playback", `codec { sound-dai = <&max98927_codec>; }`, QUATERNARY_MI2S_RX) with no extra audio-routing entries.
- UCM precedent: https://github.com/sdm660-mainline/alsa-ucm-conf — `ucm2/Xiaomi/tulip/HiFi.conf` and `ucm2/Xiaomi/jasmine/HiFi.conf`:
  ```
  SectionDevice."Speaker" {
      EnableSequence [
          cset "name='PRI_MI2S_RX Audio Mixer MultiMedia1' 1"
      ]
      DisableSequence [
          cset "name='PRI_MI2S_RX Audio Mixer MultiMedia1' 0"
      ]
      ConflictingDevices [ "Earpiece" "Headphones" ]
      Value { PlaybackPCM "hw:${CardId},0"; PlaybackPriority 300 }
  }
  ```
  The speaker still plays through frontend PCM `hw:0` (MultiMedia1); the routing mixer selects the MI2S backend. No separate PCM device is used for the speaker.

## 4. Proposed DTS diff for osborn (source: sdm660-smartisan-osborn.dts)

Rebuild the on-phone DTB from the kernel tree (the currently flashed DTB is camera-patched; apply the same DTS changes there / to the real source, not just the decompiled DTS).

```dts
/* 1) MAX98927 node: match stock mode (interleave_mode 0, or drop the property) */
&blsp_i2c2 {
	...
	speaker_amp: audio-codec@3a {
		compatible = "maxim,max98927";
		reg = <0x3a>;
		reset-gpios = <&tlmm 43 GPIO_ACTIVE_LOW>;
-		interleave_mode = <1>;
+		interleave_mode = <0>;	/* stock oscar-audio.dtsi: interleave_mode = <0> */
		#sound-dai-cells = <0>;
		status = "okay";
	};
};

/* 2) q6afedai child for SECONDARY_MI2S_RX (18 = 0x12 -> dai@12) */
&q6afedai {
	dai@12 {
		reg = <SECONDARY_MI2S_RX>;
		qcom,sd-lines = <0>;	/* SD0 = GPIO26, SoC -> amp playback */
	};

	/* existing dai@81 (LPI_MI2S_RX_0) and dai@88 (LPI_MI2S_TX_3) stay */
};

/* 3) TLMM pinctrl for secondary MI2S: GPIO24 SCK, GPIO25 WS, GPIO26 SD0, GPIO27 SD1 */
&tlmm {
	sec_mi2s_active: sec-mi2s-active-state {
		sck-pins {
			pins = "gpio24";
			function = "sec_mi2s";
			drive-strength = <8>;
			bias-disable;
		};
		ws-pins {
			pins = "gpio25";
			function = "sec_mi2s";	/* no sec_mi2s_ws function on sdm660 */
			drive-strength = <8>;
			bias-disable;
		};
		data-pins {
			pins = "gpio26", "gpio27";
			function = "sec_mi2s";
			drive-strength = <8>;
			bias-disable;
		};
	};
};

/* 4) &sound: add pinctrl state and the speaker BE DAI link */
&sound {
	pinctrl-0 = <&cdc_pdm_default>,
		    <&cdc_dmic_default>,
		    <&sec_mi2s_active>;
	pinctrl-names = "default";
	...
	sec-mi2s-dai-link {
		link-name = "Secondary MI2S Playback";

		cpu {
			sound-dai = <&q6afedai SECONDARY_MI2S_RX>;
		};

		platform {
			sound-dai = <&q6routing>;
		};

		codec {
			sound-dai = <&speaker_amp>;
		};
	};
};
```

Notes on the diff:
- `SECONDARY_MI2S_RX` is already available via `#include <dt-bindings/sound/qcom,q6afe.h>` (included at top of the osborn DTS).
- `link-name = "Secondary MI2S Playback"` is the natural name matching the q6afe-dai route / DAI widget; any name works for the BE PCM, but this matches tulip/jasmine style. Userspace speaks to `hw:0` (MultiMedia1) regardless.
- GPIO27/SD1 is only needed for the MAX98927 IV-sense capture path (stock configured it); if desired, `data-pins` can be just `"gpio26"` for playback-only.
- No change needed to `sm8250.c`, and no `qcom,sdm660-sndcard` quirk is necessary. Do not use `PRIMARY_MI2S_RX` (that would drive gpio12-15 which are used by other functions on osborn and are not wired to the amp).

## 5. Kernel config / modules

- Enable `CONFIG_SND_SOC_MAX98927=m` (currently `# CONFIG_SND_SOC_MAX98927 is not set` in `/home/mei/osborn-build/linux/.config`; depends only on I2C). Module: `snd-soc-max98927.ko`.
- Existing needed pieces are already built: `CONFIG_SND_SOC_QCOM=m`, `CONFIG_SND_SOC_QDSP6_AFE=m`, `CONFIG_SND_SOC_QDSP6_AFE_DAI=m`, `CONFIG_SND_SOC_QDSP6_AFE_CLOCKS=m`, `CONFIG_SND_SOC_QDSP6_ROUTING=m`, `CONFIG_SND_SOC_QDSP6_ASM=m`, `CONFIG_SND_SOC_QDSP6_ASM_DAI=m`, `CONFIG_SND_SOC_QCOM_COMMON=m`.
- Rebuild the DTB (`make ARCH=arm64 qcom/sdm660-smartisan-osborn.dtb` or the same build invocation used for the camera-patched image) and the module, deploy, `modprobe snd-soc-max98927` (or let udev load it), and reboot with the new DTB.
- Expected dmesg: `max98927 0-003a: MAX98927 revisionID: 0x42`; ASoC card lists the new `Secondary MI2S Playback` BE link.

## 6. ALSA mixer / UCM controls

Exact ALSA names after boot (card 0):
- `SEC_MI2S_RX Audio Mixer MultiMedia1` (q6routing; set to 1 to route MultiMedia1 -> SEC MI2S RX; also `MultiMedia2`.. exist). This is the key routing switch.
- MAX98927 controls: `Speaker Volume`, `Digital Volume`, `Amp DSP Switch`, `Ramp Switch`, `DRE Switch`, `Volume Location Switch`, `Boost Output Voltage`, `Current Limit`; DAPM mux/switch names `DAI Sel Mux` (Left/Right/LeftRight), `Amp Enable`, `BE_OUT`.
- No explicit `Amp Enable` cset is normally needed; ASoC powers it when the BE link starts (if debugging, check `amixer -c 0 cget name='DAI Sel Mux'` shows `LeftRight`).

Quick manual test (before editing UCM):
```sh
amixer -c 0 cset name='SEC_MI2S_RX Audio Mixer MultiMedia1' 1
amixer -c 0 cset name='Speaker Volume' 5        # +18 dB (0..6 -> +3..+21 dB)
amixer -c 0 cset name='Digital Volume' 56       # same as probe default 0x38
amixer -c 0 cset name='DAI Sel Mux' LeftRight
aplay -D hw:0,0 -r 48000 -c 2 -f S16_LE test.wav
```
(48 kHz / 2ch / S16_LE is required: mainline max98927 only accepts BCLK/LRCLK ratios from its table and 2ch x 16 bit = 32 BCLKs/frame; LPASS I_BIT is 1.536 MHz.)

Proposed UCM (new `ucm2/Smartisan/osborn/HiFi.conf` / `osborn.conf`, or equivalent in your existing UCM tree):
```
BootSequence [
	cset "name='Speaker Volume' 5"
	cset "name='Digital Volume' 56"
]
SectionDevice."Speaker" {
	Comment "Built-in Speaker (MAX98927)"

	EnableSequence [
		cset "name='SEC_MI2S_RX Audio Mixer MultiMedia1' 1"
		cset "name='DAI Sel Mux' LeftRight"
	]
	DisableSequence [
		cset "name='SEC_MI2S_RX Audio Mixer MultiMedia1' 0"
	]
	ConflictingDevices [
		"Earpiece"
		"Headphones"
	]
	Value {
		PlaybackPCM "hw:${CardId},0"
		PlaybackPriority 300
	}
}
```
Keep the existing Earpiece (LPI_MI2S_RX_0 Audio Mixer MultiMedia1 + PM660L routing) and Mic entries as-is; add "Speaker" to their ConflictingDevices if not already there.

## 7. Failure checklist if it still is silent

1. `dmesg | grep -iE 'max98927|Secondary MI2S|snd|asoc'`: look for `MAX98927 revisionID: 0x42`, card registration errors, DAPM "no line is assigned" (missing qcom,sd-lines) or missing route warnings.
2. Verify the new DTB actually has both `dai@12` under `&q6afedai` and the `sec-mi2s-dai-link` under `&sound` (`dtc -I dtb -O dts` on the flashed DTB).
3. `cat /sys/kernel/debug/gpio | grep -E 'gpio-24|gpio-25|gpio-26|gpio-27|gpio-43'` or `/sys/kernel/debug/pinctrl/*/pinmux-pins`: GPIO24-27 should be owned by `sec_mi2s` (`pinctrl-sdm660` / `sound`) when active; if they are still `gpio`, the pinctrl state was not applied (check `&sound pinctrl-0`).
4. `amixer -c 0 controls | grep -iE 'SEC_MI2S|Speaker Volume|Digital Volume|DAI Sel'`: if `SEC_MI2S_RX Audio Mixer` is absent, the q6routing DAPM card/backend did not register.
5. Check `/sys/kernel/debug/asoc/<card>/dapm` while playing to confirm path MM_DL1 -> SEC_MI2S_RX Audio Mixer -> SEC_MI2S_RX -> Secondary MI2S Playback -> HiFi Playback -> Amp Enable -> DAI Sel Mux -> BE_OUT.
6. Note the current local DTS has `interleave_mode = <1>` (only affects IV-sense TX/interleave programming, not playback) — set to 0 to match stock.

## Evidence URLs (summary)

- Smartisan U3ProKernel source: https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/tree/U3ProKernel
- oscar-audio.dtsi: https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/arch/arm/boot/dts/qcom/oscar-audio.dtsi
- sdm660-internal.c: https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/sound/soc/msm/sdm660-internal.c
- sdm660-common.c: https://github.com/SmartisanTech/SmartisanOS_Kernel_Source/blob/U3ProKernel/sound/soc/msm/sdm660-common.c
- sdm660-mainline linux (branches with tas2557/speaker work): https://github.com/sdm660-mainline/linux (e.g. `setotau/qcom-sdm660-7.1.y-clover-tas2557-speakers`, `m0rf30/qcom-sdm660-7.2.y-tas2557-v4`)
- sdm660-mainline UCM: https://github.com/sdm660-mainline/alsa-ucm-conf/blob/master/ucm2/Xiaomi/tulip/HiFi.conf and .../jasmine/HiFi.conf
- Local mainline files: `/home/mei/osborn-build/linux/sound/soc/qcom/sm8250.c`, `sound/soc/codecs/max98927.c`, `drivers/pinctrl/qcom/pinctrl-sdm660.c`, `sound/soc/qcom/qdsp6/{q6afe-dai.c,q6afe.c,q6routing.c,q6dsp-lpass-ports.c}`, `arch/arm64/boot/dts/qcom/sdm636-xiaomi-tulip.dts`, `sdm660-xiaomi-jasmine.dts`, `sdm845-oneplus-enchilada.dts`, `msm8953-xiaomi-daisy.dts`, `msm8953-xiaomi-tissot.dts`.
- Cached research artifacts: `C:/Users/mei/AppData/Local/Temp/opencode/osborn/research/downstream/` (fetched downstream files), `.../research/repos/alsa-ucm-conf`, `.../research/branches/`.
