import sys, time, re, hashlib, struct
sys.path.insert(0, "/mnt/c/Users/mei/AppData/Local/Temp/opencode")
from fh_lib import FH
LBA_REC = 524288; LBA_MISC = 1515544
rec = open("/mnt/c/Users/mei/AppData/Local/Temp/opencode/osborn/kx_recovery_signed9.img", "rb").read()
misc = bytearray(2*1024*1024)
misc[0:len(b"boot-recovery")] = b"boot-recovery"
misc[64:64+len(b"recovery\n")] = b"recovery\n"
open("/mnt/c/Users/mei/AppData/Local/Temp/opencode/osborn/kx_misc_bcb.img","wb").write(misc)
def send(fh, xml, timeout=8.0):
    fh.drain()
    if not fh.write(xml.encode() if isinstance(xml,str) else xml): raise RuntimeError("xml write failed")
    r = fh.wait_resp(timeout)
    return r
fh = FH()
pre = fh.drain(200,100); print("predrain", len(pre), flush=True)
conf = '<?xml version="1.0" encoding="UTF-8" ?><data><configure MemoryName="eMMC" Verbose="0" AlwaysValidate="0" MaxDigestTableSizeInBytes="2048" MaxPayloadSizeToTargetInBytes="1048576" ZLPAwareHost="0" SkipStorageInit="0" SkipWrite="0"/></data>'
ok=False
for a in range(5):
    r = send(fh, conf, 8.0)
    if b"ACK" in r: ok=True; print("configure ACK", fh.resp(r)[:1], flush=True); break
    print("configure retry", fh.resp(r)[:2], flush=True); time.sleep(1)
if not ok: sys.exit(2)
def program(fh, lba, data, name):
    sha = hashlib.sha256(data).hexdigest()
    nsec = len(data)//512
    print(f"== program {name} lba {lba} sec {nsec} sha {sha[:16]}", flush=True)
    px = f'<?xml version="1.0" ?><data><program SECTOR_SIZE_IN_BYTES="512" num_partition_sectors="{nsec}" physical_partition_number="0" start_sector="{lba}"/></data>'
    b = send(fh, px, 8.0)
    print(" program resp:", fh.resp(b)[:1], fh.logs(b)[:2], flush=True)
    if b"ACK" not in b: raise RuntimeError("program not ACK "+name)
    off=0; CH=65536; t0=time.time()
    while off < len(data):
        part=data[off:off+CH]
        for attempt in range(4):
            try: fh.ep_out.write(part, timeout=5000); break
            except Exception as e:
                print("  write err", off, repr(e), flush=True); fh.drain(); time.sleep(0.1)
        else: raise RuntimeError("data write failed")
        off += len(part)
    print(f" sent {off} bytes in {time.time()-t0:.1f}s", flush=True)
    got=b""; t0=time.time()
    while time.time()-t0 < 60:
        try:
            d=bytes(bytearray(fh.ep_in.read(0x4000, timeout=1500)))
            if d: got += d
        except Exception:
            if re.search(rb"<response ", got): break
            continue
        if re.search(rb"<response ", got): break
    print(" after-data:", fh.resp(got)[:2], fh.logs(got)[:2], flush=True)
    if not any("ACK" in x for x in fh.resp(got)): raise RuntimeError("no ACK after data "+name)
    print(" readback...", flush=True)
    rb = fh.read(0, lba, nsec, timeout=240.0)
    m = hashlib.sha256(rb).hexdigest() == sha
    print(f" readback {len(rb)} match={m}", flush=True)
    if not m: raise RuntimeError("sha mismatch "+name)
program(fh, LBA_REC, rec, "recovery")
program(fh, LBA_MISC, bytes(misc), "misc(BCB)")
print("sending power reset", flush=True)
try: fh.ep_out.write(b'<?xml version="1.0" ?><data><power value="reset"/></data>', timeout=3000)
except Exception as e: print("power reset write:", repr(e))
time.sleep(2)
try:
    r=fh.wait_resp(5.0); print("reset resp", fh.resp(r)[:2], fh.logs(r)[:2])
except Exception as e: print("reset resp err", repr(e))
print("FLASH RECOVERY + MISC DONE")
