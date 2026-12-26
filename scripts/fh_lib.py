import time, re, struct, usb.core, usb.util

class FH:
    def __init__(self, vid=0x05c6, pid=0x9008):
        self.dev = usb.core.find(idVendor=vid, idProduct=pid)
        if self.dev is None: raise RuntimeError("device not found")
        for i in range(6):
            try:
                if self.dev.is_kernel_driver_active(i): self.dev.detach_kernel_driver(i)
            except Exception: pass
        cfg = self.dev.get_active_configuration(); intf = cfg[(0, 0)]
        self.ep_in = usb.util.find_descriptor(intf, custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN)
        self.ep_out = usb.util.find_descriptor(intf, custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT)

    def drain(self, max_reads=400, idle=250):
        out = b""; idle_n = 0
        for _ in range(max_reads):
            try:
                d = bytes(bytearray(self.ep_in.read(0x4000, timeout=idle)))
                if d: out += d; idle_n = 0
                else: idle_n += 1
            except Exception:
                idle_n += 1
                if idle_n >= 3: break
        return out

    def write(self, b, tries=8):
        for k in range(tries):
            try:
                self.ep_out.write(b if isinstance(b, (bytes, bytearray)) else b.encode(), timeout=3000); return True
            except Exception:
                self.drain(); time.sleep(0.15)
        return False

    def wait_resp(self, timeout=10.0):
        b = b""; t0 = time.time()
        while time.time() - t0 < timeout:
            try:
                d = bytes(bytearray(self.ep_in.read(0x4000, timeout=1000)))
                if d: b += d
            except Exception:
                if re.search(rb"<response ", b): break
                continue
            if re.search(rb"<response ", b): break
        return b

    def logs(self, b):
        return [x.decode("utf-8", "replace") for x in re.findall(rb'<log value="([^"]*)"', b)]

    def resp(self, b):
        return [x.decode("utf-8", "replace") for x in re.findall(rb'<response ([^>]*)/>', b)]

    def configure(self, mem="eMMC", skip_init=0, skip_write=0):
        self.drain()
        conf = f'<?xml version="1.0" encoding="UTF-8" ?><data><configure MemoryName="{mem}" Verbose="0" AlwaysValidate="0" MaxDigestTableSizeInBytes="2048" MaxPayloadSizeToTargetInBytes="1048576" ZLPAwareHost="1" SkipStorageInit="{skip_init}" SkipWrite="{skip_write}"/></data>'.encode()
        if not self.write(conf): return False, b"write failed"
        return True, self.wait_resp(10.0)

    def read(self, lun, start, count, timeout=90.0):
        self.drain()
        rdx = f'<?xml version="1.0" ?><data><read SECTOR_SIZE_IN_BYTES="512" num_partition_sectors="{count}" physical_partition_number="{lun}" start_sector="{start}"/></data>'.encode()
        if not self.write(rdx): raise RuntimeError("read xml write failed")
        b = self.wait_resp(10.0)
        if b"ACK" not in b: raise RuntimeError("read not ACK: " + repr(b[:200]))
        need = count * 512; data = bytearray(); t0 = time.time()
        while len(data) < need and time.time() - t0 < timeout:
            try:
                d = bytes(bytearray(self.ep_in.read(min(need - len(data), 16384), timeout=3000)))
                data += d
            except Exception:
                break
        self.drain()
        if len(data) != need: raise RuntimeError(f"short read {len(data)}/{need}")
        return bytes(data)

    def program(self, lun, start, data, chunk=65536, timeout=30.0):
        self.drain()
        nsec = (len(data) + 511) // 512
        if len(data) % 512: data = data + b"\x00" * (512 - (len(data) % 512))
        px = f'<?xml version="1.0" ?><data><program SECTOR_SIZE_IN_BYTES="512" num_partition_sectors="{nsec}" physical_partition_number="{lun}" start_sector="{start}"/></data>'.encode()
        if not self.write(px): raise RuntimeError("program xml write failed")
        b = self.wait_resp(10.0)
        resp = self.resp(b)
        if not any("ACK" in r for r in resp): raise RuntimeError("program not ACK: " + repr(b[:300]) + " logs=" + repr(self.logs(b)[:3]))
        off = 0
        while off < len(data):
            part = data[off:off+chunk]
            if not self.write(part): raise RuntimeError("data write failed at %d" % off)
            # ZLP after each chunk
            try: self.ep_out.write(b"", timeout=1500)
            except Exception: pass
            off += len(part)
        # final response
        b2 = self.wait_resp(timeout)
        return b2
