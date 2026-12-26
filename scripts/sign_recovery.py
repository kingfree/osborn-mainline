import gzip, struct, hashlib, subprocess, os
base='/mnt/c/Users/mei/AppData/Local/Temp/opencode/'
img=open(base+'osborn/mainline-build/Image','rb').read()
dtb=open(base+'osborn/night-research/A-firstlight/board-rebootmode-qcom-mem0-ramoops-rgp.dtb','rb').read()
rd=open(base+'osborn/night-research/initramfs-persist.cpio.gz','rb').read()
gz=gzip.compress(img, compresslevel=6, mtime=0)
kernel=gz+dtb
page=4096
hdr=bytearray(page); hdr[0:8]=b'ANDROID!'
# P0 (2026-12-27): enable GICv3 pseudo-NMI hardlockup detector (fixes
# 'watchdog: Hard watchdog permanently disabled'), panic-on-lockup so a hang
# auto-reboots after 10 s, and USB ACM console (ttyGS0 -> host COM5).
# NOTE: ABL appends 'loglevel=0' after our cmdline, so runtime kernel.printk
# must be raised by /etc/sysctl.d/90-hang.conf (see scripts/hang-fix/).
# The DTB chosen/bootargs should carry the same string (ABL merges both).
cmd=b'console=tty0 console=ttyGS0,115200 loglevel=7 keep_bootcon nokaslr irqchip.gicv3_pseudo_nmi=1 nmi_watchdog=panic softlockup_panic=1 panic=10 oops=panic'
hdr[64:576]=cmd.ljust(512,b'\0')
struct.pack_into('<10I',hdr,8,len(kernel),0x8000,len(rd),0x1000000,0,0xf00000,0x100,page,0,0xe04092a)
def align(b,m): return b + b'\0'*((m-len(b)%m)%m)
pre=bytes(hdr)+align(kernel,page)+align(rd,page)
sigoff=((len(pre)+page-1)//page)*page
pre=pre+b'\0'*(sigoff-len(pre))
print('ks',len(kernel),'rs',len(rd),'sigoff',hex(sigoff))
def der_len(n):
    if n<128: return bytes([n])
    b=n.to_bytes((n.bit_length()+7)//8,'big'); return bytes([0x80|len(b)])+b
target=b'/recovery'
ts=b'\x13'+der_len(len(target))+target
oi=b'\x02\x04'+sigoff.to_bytes(4,'big')
attrs_body=ts+oi
attrs=b'\x30'+der_len(len(attrs_body))+attrs_body
signable=pre+attrs
open('/tmp/signable.bin','wb').write(signable)
r=subprocess.run(['openssl','dgst','-sha256','-sign','/tmp/keys/testkey.pem','-out','/tmp/sig.bin','/tmp/signable.bin'],capture_output=True,text=True)
print('openssl sign rc',r.returncode,r.stderr[:200])
sig=open('/tmp/sig.bin','rb').read()
print('sig len',len(sig))
cert=open('/tmp/keys/testkey.x509.der','rb').read()
alg=bytes.fromhex('300d06092a864886f70d01010b0500')
sig_oct=b'\x04\x82\x01\x00'+sig
ver=b'\x02\x01\x01'
body=ver+cert+alg+attrs+sig_oct
outer=b'\x30\x82'+len(body+ (b'') ).to_bytes(2,'big') if False else None
# DER length for outer (len > 65535? body ~ 3+1196+15+19+260 = 1493)
def seq(body):
    return b'\x30'+der_len(len(body))+body
outer=seq(body)
print('cert len',len(cert),'attrs',attrs.hex(),'outer len',len(outer))
out=pre+outer
# verify locally
H=hashlib.sha256(pre+attrs).digest()
rec=subprocess.run(['openssl','pkeyutl','-verifyrecover','-pubin','-inkey','/tmp/keys/testkey.x509.pem'],capture_output=True)
# use openssl dgst -verify
open('/tmp/msg.bin','wb').write(pre+attrs)
open('/tmp/sig.bin','wb').write(sig)
open('/tmp/pub.pem','wb').write(subprocess.run(['openssl','x509','-in','/tmp/keys/testkey.x509.pem','-pubkey','-noout'],capture_output=True).stdout)
v=subprocess.run(['openssl','dgst','-sha256','-verify','/tmp/pub.pem','-signature','/tmp/sig.bin','/tmp/msg.bin'],capture_output=True,text=True)
print('local verify:',v.stdout.strip(),v.stderr.strip()[:100])
out_padded=out+b'\0'*(64*1024*1024-len(out))
p=base+'osborn/kx_recovery_signed9.img'
open(p,'wb').write(out_padded)
print('wrote',p,len(out_padded),hashlib.sha256(out_padded).hexdigest())
