import os, shutil
src = '/mnt/c/Users/mei/AppData/Local/Temp/opencode/osborn/night-research/A-firstlight/src'
dst = '/mnt/c/Users/mei/AppData/Local/Temp/opencode/osborn/night-research/persist-src'
os.makedirs(dst, exist_ok=True)
for f in ['init','build-initramfs.sh','fetch-alpine.py','physmem.c','save-log','reboot-android','reboot-hard','reboot-psci','authorized_keys']:
    s = os.path.join(src,f); d = os.path.join(dst,f)
    if os.path.exists(s): shutil.copy2(s,d)
s = open(os.path.join(src,'init')).read()

# 1) logfs auto-detect
s = s.replace('LOGFS=/dev/mmcblk0p27', 'LOGFS=/dev/mmcblk0p27\n[ -b /dev/mmcblk1p27 ] && LOGFS=/dev/mmcblk1p27')

# 2) add try_boot_root function before main section
func = r'''
ROOTDEV=/dev/mmcblk1p49
try_boot_root() {
	i=0
	while [ ! -b "$ROOTDEV" ] && [ $i -lt 20 ]; do sleep 1; i=$((i + 1)); done
	if [ ! -b "$ROOTDEV" ]; then
		klog "ROOTDEV_ABSENT $ROOTDEV"
		return 1
	fi
	mkdir -p /newroot
	if ! mount -t ext4 -o rw,noatime "$ROOTDEV" /newroot 2>/tmp/rootmnt.err; then
		klog "ROOT_MOUNT_FAIL $ROOTDEV: $(cat /tmp/rootmnt.err 2>/dev/null | tr '\n' ' ')"
		return 1
	fi
	if [ ! -x /newroot/sbin/init ]; then
		klog "ROOT_NO_INIT on $ROOTDEV"
		umount /newroot 2>/dev/null
		return 1
	fi
	klog "ROOT_MOUNTED $ROOTDEV -> /newroot; switching to /sbin/init"
	for m in proc sys dev; do
		mount -o move "/$m" "/newroot/$m" 2>/tmp/mv.err || {
			klog "MOVE_FAIL /$m: $(cat /tmp/mv.err 2>/dev/null | tr '\n' ' ')"
			umount "/$m" 2>/dev/null
			[ "$m" = dev ] && mount -t devtmpfs devtmpfs "/newroot/dev" 2>/dev/null
			[ "$m" = proc ] && mount -t proc proc "/newroot/proc" 2>/dev/null
			[ "$m" = sys ] && mount -t sysfs sysfs "/newroot/sys" 2>/dev/null
		}
	done
	sync
	exec switch_root /newroot /sbin/init
}

'''
marker = 'setup_gadget\n\ntries=0\n'
assert marker in s
s = s.replace(marker, func + marker, 1)

# 3) insert early bind + boot attempt before while loop
old = 'setup_gadget\n\ntries=0\n[ -b "$LOGFS" ] && flush_logfs\n\nwhile true; do\n'
new = '''setup_gadget

tries=0
[ -b "$LOGFS" ] && flush_logfs

boot_tries=0
while [ $boot_tries -lt 20 ]; do
	boot_tries=$((boot_tries + 1))
	if [ -z "$BOUND" ]; then
		try_bind && setup_net
	fi
	[ -n "$BOUND" ] && break
	sleep 1
done
try_boot_root || klog "ROOT_BOOT_UNAVAILABLE falling back to initramfs shell"

while true; do
'''
assert old in s
s = s.replace(old, new, 1)
open(os.path.join(dst,'init'),'w').write(s)
print('patched init written', len(s))
