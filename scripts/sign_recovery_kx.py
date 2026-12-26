#!/usr/bin/env python3
"""Sign an Android boot v0 recovery image for osborn (kernel Image gz + DTB, persist initramfs,
AOSP testkey BootSignature). Usage:
  sign_recovery_kx.py --dtb PATH --cmdline STR --out PATH [--kernel PATH] [--ramdisk PATH] [--keydir DIR]
"""
import gzip, struct, hashlib, subprocess, sys, os, argparse
BASE='/mnt/c/Users/mei/AppData/Local/Temp/opencode/'
ap=argparse.ArgumentParser()
ap.add_argument('--kernel', default=BASE+'osborn/mainline-build/Image')
ap.add_argument('--dtb', required=True)
ap.add_argument('--ramdisk', default=BASE+'osborn/night-research/initramfs-persist.cpio.gz')
ap.add_argument('--cmdline', required=True)
ap.add_argument('--out', required=True)
ap.add_argument('--keydir', default='/tmp/keys')
a=ap.parse_args()
img=open(a.kernel,'rb').read()
dtb=open(a.dtb,'rb').read()
rd=open(a.ramdisk,'rb').read()
cmd=a.cmdline.encode()
assert len(cmd) < 511, 'cmdline too long for boot v0 header'
gz=gzip.compress(img, compresslevel=6, mtime=0)
kernel=gz+dtb
page=4096
hdr=bytearray(page); hdr[0:8]=b'ANDROID!'
hdr[64:576]=cmd.ljust(512,b'\0')
struct.pack_into('<10I',hdr,8,len(kernel),0x8000,len(rd),0x1000000,0,0xf00000,0x100,page,0,0xe04092a)
def align(b,m): return b + b'\0'*((m-len(b)%m)%m)
pre=bytes(hdr)+align(kernel,page)+align(rd,page)
sigoff=((len(pre)+page-1)//page)*page
pre=pre+b'\0'*(sigoff-len(pre))
print('kernel',len(kernel),'ramdisk',len(rd),'dtb',len(dtb),'sigoff',hex(sigoff),'cmdline',len(cmd))
def der_len(n):
    if n<128: return bytes([n])
    b=n.to_bytes((n.bit_length()+7)//8,'big'); return bytes([0x80|len(b)])+b
target=b'/recovery'
ts=b'\x13'+der_len(len(target))+target
oi=b'\x02\x04'+sigoff.to_bytes(4,'big')
attrs_body=ts+oi
attrs=b'\x30'+der_len(len(attrs_body))+attrs_body
signable=pre+attrs
msg='/tmp/kx_signable.bin'; sigf='/tmp/kx_sig.bin'
open(msg,'wb').write(signable)
r=subprocess.run(['openssl','dgst','-sha256','-sign',os.path.join(a.keydir,'testkey.pem'),'-out',sigf,msg],capture_output=True,text=True)
if r.returncode!=0: sys.exit('openssl sign failed: '+r.stderr)
sig=open(sigf,'rb').read()
cert=open(os.path.join(a.keydir,'testkey.x509.der'),'rb').read()
alg=bytes.fromhex('300d06092a864886f70d01010b0500')
sig_oct=b'\x04\x82\x01\x00'+sig
ver=b'\x02\x01\x01'
body=ver+cert+alg+attrs+sig_oct
def seq(body): return b'\x30'+der_len(len(body))+body
outer=seq(body)
out=pre+outer
open('/tmp/kx_pub.pem','wb').write(subprocess.run(['openssl','x509','-in',os.path.join(a.keydir,'testkey.x509.pem'),'-pubkey','-noout'],capture_output=True).stdout)
v=subprocess.run(['openssl','dgst','-sha256','-verify','/tmp/kx_pub.pem','-signature',sigf,msg],capture_output=True,text=True)
print('local verify:',v.stdout.strip(),v.stderr.strip()[:100])
if 'Verified OK' not in v.stdout: sys.exit('signature verify failed')
assert len(out) < 64*1024*1024
out_padded=out+b'\0'*(64*1024*1024-len(out))
open(a.out,'wb').write(out_padded)
print('wrote',a.out,len(out_padded),hashlib.sha256(out_padded).hexdigest())
