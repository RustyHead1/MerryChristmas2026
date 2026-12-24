"""把 encode.html 编好的 Opus 数据包装进 Ogg 文件（RFC 7845），写进 ../assets。"""
import os
import struct

HERE = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
TABLE = []
for i in range(256):
    r = i << 24
    for _ in range(8):
        r = (r << 1) ^ 0x04c11db7 if r & 0x80000000 else r << 1
    TABLE.append(r & 0xffffffff)


def page(packets, granule, seq, flags):
    lace = b''.join(b'\xff' * (len(p) // 255) + bytes([len(p) % 255]) for p in packets)
    h = b'OggS' + struct.pack('<BBqIIIB', 0, flags, granule, 0x4e6f656c, seq, 0, len(lace)) + lace + b''.join(packets)
    c = 0
    for b in h:
        c = ((c << 8) & 0xffffffff) ^ TABLE[(c >> 24) ^ b]
    return h[:22] + struct.pack('<I', c) + h[26:]


def write(name, skip=312):
    d = open('%s/tmp/%s.opus' % (HERE, name), 'rb').read()
    frames, o, pk = struct.unpack_from('<I', d)[0], 4, []
    while o < len(d):
        n = struct.unpack_from('<I', d, o)[0]; pk.append(d[o + 4:o + 4 + n]); o += 4 + n
    out = page([b'OpusHead' + struct.pack('<BBHIhB', 1, 2, skip, 48000, 0, 0)], 0, 0, 2)
    v = b'noel'
    out += page([b'OpusTags' + struct.pack('<I', len(v)) + v + struct.pack('<I', 0)], 0, 1, 0)
    end, seq, at = min(frames + skip, len(pk) * 960), 2, 0
    pk = pk[:-(-end // 960)]
    while at < len(pk):
        k, lace = at, 0
        while k < len(pk) and k - at < 50 and lace + len(pk[k]) // 255 + 1 <= 255:
            lace += len(pk[k]) // 255 + 1; k += 1
        last = k == len(pk)
        out += page(pk[at:k], end if last else k * 960, seq, 4 if last else 0)
        at, seq = k, seq + 1
    open('%s/../assets/%s.ogg' % (HERE, name), 'wb').write(out)
    print('%s.ogg %.2f MB  %.2f 秒' % (name, len(out) / 1e6, (end - skip) / 48000))


for n in ('noel', 'chime', 'pop'):
    write(n)
