# Osborn WCN3990 WiFi scan-crash fix

## Root cause
The stock WLAN firmware wlanmdsp.mbn (WLAN.HL.1.0.1.c2-00350) crashes inside the
modem's WLAN RT (err_qdi.c:459 ... PC=b00a...) when ath10k requests channel-stat
events during scan (and on unsupported quiet-mode WMI command).  The sdm660-mainline
ath10k driver gates workarounds behind firmware feature bits; the old 60-byte
firmware-5.bin descriptor only advertised wowlan,mgmt-tx-by-ref,non-bmi.

## Fix
Regenerate /lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin with
sdm660-mainline/qca-swiss-army-knife ath10k-fwencoder:

    ath10k-fwencoder --modify \
      --features=wowlan,mgmt-tx-by-ref,non-bmi,no-chan-stat-event,no-quiet-mode,passive-scan-5ghz \
      firmware-5.bin

Result: features wowlan,mgmt-tx-by-reference,non-bmi,no-chan-stat-event,no-quiet-mode,passive-scan-5ghz,
crc32 91124898 (old descriptor had only wowlan,mgmt-tx-by-reference,non-bmi, crc32 5bbee4a4).
No wlanmdsp.mbn change needed; no kernel rebuild needed (the running 7.4.0-sdm660
ath10k modules already contain feature bits 23-25).

## Files
- firmware-5.bin           new descriptor (60 B)
- firmware-5.bin.orig      original descriptor from phone
- ath10k-fwencoder         tool (sdm660-mainline/qca-swiss-army-knife master)
- apply-wifi-fix.sh        installs firmware-5.bin on the phone

## Phone state
- board-2.bin: custom built from stock bdwlan.bin (/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin)
- wlanmdsp.mbn: stock c2-00350 in /lib/firmware/qcom/sdm660/osborn/ and /lib/firmware/wlanmdsp.mbn
- enabled at boot: osborn-wifi-init.service, NetworkManager.service
