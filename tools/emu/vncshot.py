# SPDX-License-Identifier: MIT
"""Grab one full frame from a VNC server (no auth, raw encoding) and save as PNG."""
import socket, struct, sys, zlib
host, port, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
keys = [int(k, 16) for k in sys.argv[4:]]   # optional X keysyms to press instead of grabbing (out = "-")
s = socket.create_connection((host, port), timeout=10)
def rx(n):
    b = b''
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c: raise EOFError
        b += c
    return b
ver = rx(12)
if ver >= b'RFB 003.007':
    s.sendall(b'RFB 003.008\n')
    n = rx(1)[0]; types = rx(n)
    assert 1 in types, types
    s.sendall(b'\x01'); assert struct.unpack('>I', rx(4))[0] == 0
else:
    s.sendall(b'RFB 003.003\n')
    assert struct.unpack('>I', rx(4))[0] == 1
s.sendall(b'\x01')
w, h = struct.unpack('>HH', rx(4)); rx(16); rx(struct.unpack('>I', rx(4))[0])
if keys:
    import time
    s.sendall(struct.pack('>BBHH', 5, 1, 300, 250)); time.sleep(0.1)
    s.sendall(struct.pack('>BBHH', 5, 0, 300, 250)); time.sleep(0.3)
    for k in keys:
        s.sendall(struct.pack('>BBxxI', 4, 1, k)); time.sleep(0.15)
        s.sendall(struct.pack('>BBxxI', 4, 0, k)); time.sleep(0.15)
    sys.exit(0)
s.sendall(struct.pack('>BxxxBBBBHHHBBBxxx', 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
s.sendall(struct.pack('>BxHi', 2, 1, 0))
s.sendall(struct.pack('>BBHHHH', 3, 0, 0, 0, w, h))
fb = bytearray(w * h * 3)
while True:
    t = rx(1)[0]
    if t != 0:
        if t == 2: continue          # bell
        raise SystemExit(f'unexpected message {t}')
    rx(1); nr = struct.unpack('>H', rx(2))[0]
    for _ in range(nr):
        x, y, rw, rh, enc = struct.unpack('>HHHHi', rx(12))
        assert enc == 0, enc
        data = rx(rw * rh * 4)
        for j in range(rh):
            for i in range(rw):
                b0, g0, r0, _ = data[(j * rw + i) * 4:(j * rw + i) * 4 + 4]
                o = ((y + j) * w + x + i) * 3
                fb[o:o + 3] = bytes((r0, g0, b0))
    break
rows = b''.join(b'\0' + bytes(fb[y * w * 3:(y + 1) * w * 3]) for y in range(h))
def ch(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b))
open(out, 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(rows)) + ch(b'IEND', b''))
print(out, w, h)
