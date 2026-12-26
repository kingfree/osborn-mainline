#!/bin/bash
# Build initramfs-ncm.cpio.gz for the osborn mainline first-light (USB NCM + SSH).
# Run inside WSL (Ubuntu):  bash build-initramfs.sh [output.cpio.gz]
# Network: downloads Alpine edge aarch64 busybox-static + dropbear (+ musl,
# zlib, skalibs, utmps deps) through fetch-alpine.py (aliyun / tuna mirror first).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
A=$(cd "$HERE/.." && pwd)
OUT=${1:-$A/initramfs-ncm.cpio.gz}
W=${WORK:-/tmp/osborn-a-firstlight}
PKGS=$W/pkgs-aarch64
X86=$W/x86/bin/busybox.static
CC=${CC:-aarch64-linux-gnu-gcc}
mkdir -p "$W"

# 1. Alpine packages
python3 "$HERE/fetch-alpine.py" aarch64 "$PKGS" busybox-static dropbear >/dev/null
if [ ! -x "$X86" ]; then
	python3 "$HERE/fetch-alpine.py" x86_64 "$W/pkgs-x86_64" busybox-static >/dev/null
	mkdir -p "$W/x86"
	tar -xzf "$W"/pkgs-x86_64/busybox-static-*.apk -C "$W/x86" 2>/dev/null || true
fi

ROOT=$W/build-root
rm -rf "$ROOT"
mkdir -p "$ROOT"/bin "$ROOT"/sbin "$ROOT"/usr/bin "$ROOT"/usr/sbin "$ROOT"/etc/dropbear          "$ROOT"/lib "$ROOT"/usr/lib "$ROOT"/proc "$ROOT"/sys "$ROOT"/dev "$ROOT"/tmp          "$ROOT"/root/.ssh "$ROOT"/var/run "$ROOT"/var/empty "$ROOT"/run "$ROOT"/logfs

# 2. unpack the packages
for a in "$PKGS"/busybox-static-*.apk "$PKGS"/dropbear-*.apk "$PKGS"/musl-*.apk          "$PKGS"/utmps-*.apk "$PKGS"/skalibs-*.apk "$PKGS"/zlib-*.apk; do
	tar -xzf "$a" -C "$ROOT" --exclude='.PKGINFO' --exclude='.SIGN.*' 2>/dev/null || true
done

# 3. static busybox + applet symlinks (Alpine's static busybox has no devmem/
#    telnetd/httpd; /bin/physmem replaces devmem, busybox nc replaces telnetd)
cp -f "$ROOT/bin/busybox.static" "$ROOT/bin/busybox"
chmod 755 "$ROOT/bin/busybox"
APPLETS="sh ash mount umount mkdir rmdir mknod ls cat echo printf sleep usleep dmesg
grep egrep fgrep sed awk cut tr head tail wc tee dd od hexdump xxd ip ifconfig route
nc mdev getty setsid cttyhack reboot poweroff halt sync uname hostname date uptime
free ps kill killall pkill pgrep pidof stat touch chmod chown ln readlink realpath
basename dirname find xargs which env printenv test [ true false seq yes du df more
less vi tar gzip gunzip zcat sha256sum md5sum base64 watch timeout flock blkid
mountpoint switch_root clear stty id whoami groups logger top fdisk fstrim lsblk
lsmod insmod rmmod modinfo klogd syslogd logread chvt openvt deallocvt setconsole
showkey loadkmap fsync rev"
for app in $APPLETS; do
	ln -sf busybox "$ROOT/bin/$app"
done

# 4. our static helpers and scripts
"$CC" -static -O2 -s -Wall -Wextra -o "$ROOT/bin/physmem" "$HERE/physmem.c"
install -m 755 "$HERE/init" "$ROOT/init"
install -m 755 "$HERE/save-log" "$ROOT/bin/save-log"
install -m 755 "$HERE/reboot-android" "$ROOT/bin/reboot-android"
install -m 755 "$HERE/reboot-hard" "$ROOT/bin/reboot-hard"
install -m 755 "$HERE/reboot-psci" "$ROOT/bin/reboot-psci"

# 5. account files (root has a blank password in /etc/shadow; dropbear only
#    accepts it because it runs with -B; public-key auth is the primary path)
cat > "$ROOT/etc/passwd" <<'EOP'
root:x:0:0:root:/root:/bin/sh
nobody:x:65534:65534:nobody:/nonexistent:/bin/false
EOP
cat > "$ROOT/etc/group" <<'EOG'
root:x:0:root
nobody:x:65534:
EOG
cat > "$ROOT/etc/shadow" <<'EOS'
root::19000:0:99999:7:::
nobody:!::0:99999:7:::
EOS
printf '/bin/sh\n/bin/ash\n' > "$ROOT/etc/shells"
install -m 600 "$HERE/authorized_keys" "$ROOT/root/.ssh/authorized_keys"
chmod 700 "$ROOT/root" "$ROOT/root/.ssh" "$ROOT/etc/dropbear" "$ROOT/var/empty"
cat > "$ROOT/etc/motd" <<'EOM'
osborn first-light initramfs (mainline, USB NCM + SSH)
  ssh root@172.16.42.1          (key: keys/id_ed25519_osborn, or blank password)
  nc 172.16.42.1 2323           (raw root shell fallback, no login)
  /dev/ttyGS0 @ 115200          (ACM serial console)
  /bin/save-log                 refresh evidence + next raw logfs slot
  /bin/reboot-android           restart_reason=0x77665501 + PS_HOLD hard reset
  /bin/reboot-psci              PSCI SYSTEM_RESET (expected to land in 900E)
EOM
rm -f "$ROOT/.PKGINFO" "$ROOT"/.SIGN.* "$ROOT"/etc/dropbear/* 2>/dev/null || true

chmod 1777 "$ROOT/tmp"
chmod 755 "$ROOT" "$ROOT"/bin "$ROOT"/sbin "$ROOT"/etc "$ROOT"/lib "$ROOT"/usr           "$ROOT"/proc "$ROOT"/sys "$ROOT"/dev "$ROOT"/root "$ROOT"/var "$ROOT"/run "$ROOT"/logfs

# 6. pack (newc, root-owned, sorted, gzip -9)
( cd "$ROOT" && find . -mindepth 1 | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet ) | gzip -9 > "$OUT"
echo "built $OUT ($(stat -c %s "$OUT") bytes) sha256=$(sha256sum "$OUT" | cut -d' ' -f1)"

# 7. host-side self checks
gzip -t "$OUT" && echo "gzip -t OK"
for s in init save-log reboot-android reboot-hard reboot-psci; do
	"$X86" sh -n "$HERE/$s" || { echo "sh -n FAILED: $s"; exit 1; }
done
echo "busybox sh -n OK (init + 4 helper scripts)"
file "$ROOT/bin/busybox" "$ROOT/bin/physmem"
echo "--- cpio check (extract to fresh dir) ---"
CHK=$W/check-root; rm -rf "$CHK"; mkdir -p "$CHK"
zcat "$OUT" | ( cd "$CHK" && cpio -id --quiet 2>/dev/null )
stat -c '%a %U:%G %n' "$CHK/init" "$CHK/bin/physmem" "$CHK/bin/busybox" "$CHK/usr/sbin/dropbear" "$CHK/root/.ssh/authorized_keys" "$CHK/etc/shadow"
[ "$(stat -c %a "$CHK/init")" = "755" ] && echo "/init is 0755: OK"
file "$CHK/init" "$CHK/bin/busybox" "$CHK/bin/physmem" | sed 's/^/  /'
for l in libz.so.1 libutmps.so.0.1 libskarnet.so.2.16 libc.musl-aarch64.so.1; do
	[ -e "$CHK/usr/lib/$l" ] || [ -e "$CHK/lib/$l" ] || { echo "MISSING dropbear lib $l"; exit 1; }
done
[ -e "$CHK/lib/ld-musl-aarch64.so.1" ] || { echo "MISSING musl loader"; exit 1; }
echo "dropbear runtime libs present: OK"
echo "top-level entries: $(ls -A "$CHK" | tr '\n' ' ')"
