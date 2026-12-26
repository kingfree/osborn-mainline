import struct
bdf = open('/tmp/osborn-fw/modem-image/bdwlan.bin','rb').read()
print('bdf', len(bdf), bdf[:16].hex())
def align4(b): return b + b'\x00' * ((4 - len(b) % 4) % 4)
def ie(id, data): return struct.pack('<II', id, len(data)) + align4(data)
names = ['bus=snoc,qmi-board-id=ff,qmi-chip-id=140,variant=smartisan_osborn',
         'bus=snoc,qmi-board-id=ff,qmi-chip-id=140',
         'bus=snoc,qmi-board-id=ff']
out = bytearray(b'QCA-ATH10K-BOARD\x00')
out += b'\x00' * ((4 - len(out) % 4) % 4)
for n in names:
    inner = ie(0, n.encode()) + ie(1, bdf)
    out += ie(0, inner)
open('/tmp/osborn-fw/board-2.bin','wb').write(out)
print('wrote board-2.bin', len(out))
