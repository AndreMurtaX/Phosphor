#!/usr/bin/env python3
"""Makes box.ttf, the font of tests/games/06_fonts.bas.

One visible glyph: a solid square, 1000 units each side of an em of 1000, standing on the
baseline. It is what 'A' and the snowman (U+2603) show, so what a text of size 20 must
draw is known by arithmetic: squares of 20 by 20 pixels, side by side. Nobody's font is
copied. Run it from the repository's root to make the file again; it gives the same bytes.
"""
import struct

UNITS = 1000


def square():
    points = [(0, 0), (0, UNITS), (UNITS, UNITS), (UNITS, 0)]
    out = struct.pack('>hhhhh', 1, 0, 0, UNITS, UNITS)      # one contour, its box
    out += struct.pack('>HH', 3, 0)                         # its last point; no program
    out += bytes([1] * 4)                                   # on the curve, 16-bit deltas
    x = y = 0
    xs = ys = b''
    for px, py in points:
        xs += struct.pack('>h', px - x)
        ys += struct.pack('>h', py - y)
        x, y = px, py
    out += xs + ys
    return out + b'\0' * (-len(out) % 4)


glyph = square()
loca = struct.pack('>IIII', 0, 0, 0, len(glyph))            # .notdef and space are empty
hmtx = struct.pack('>HhHhHh', UNITS, 0, UNITS, 0, UNITS, 0)
head = struct.pack('>IIIIHHQQhhhhHHhhh', 0x10000, 0x10000, 0, 0x5F0F3CF5, 0, UNITS,
                   0, 0, 0, 0, UNITS, UNITS, 0, 8, 2, 1, 0)
hhea = struct.pack('>IhhhHhhhhhhhhhhhH', 0x10000, UNITS, 0, 0, UNITS, 0, 0, UNITS,
                   1, 0, 0, 0, 0, 0, 0, 0, 3)
maxp = struct.pack('>IHHHHHHHHHHHHHH', 0x10000, 3, 4, 1, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0)


def cmap():
    # format 4: space, A, U+2603, and the end
    first = last = [0x20, 0x41, 0x2603, 0xFFFF]
    glyphs = [1, 2, 2, 0]
    n = len(first)
    delta = [(g - c) & 0xFFFF for g, c in zip(glyphs, first)]
    delta[-1] = 1
    body = struct.pack('>HHHH', n * 2, 8, 2, 0)
    body += struct.pack('>%dH' % n, *last) + b'\0\0' + struct.pack('>%dH' % n, *first)
    body += struct.pack('>%dH' % n, *delta) + b'\0\0' * n
    table = struct.pack('>HHH', 4, len(body) + 6, 0) + body
    return struct.pack('>HH', 0, 1) + struct.pack('>HHI', 3, 1, 12) + table


def checksum(data):
    data += b'\0' * (-len(data) % 4)
    return sum(struct.unpack('>%dI' % (len(data) // 4), data)) & 0xFFFFFFFF


tables = {b'cmap': cmap(), b'glyf': glyph, b'head': head, b'hhea': hhea,
          b'hmtx': hmtx, b'loca': loca, b'maxp': maxp}
offset = 12 + 16 * len(tables)
directory = struct.pack('>IHHHH', 0x10000, len(tables), 64, 2, len(tables) * 16 - 64)
data = b''
for tag in sorted(tables):
    t = tables[tag]
    directory += tag + struct.pack('>III', checksum(t), offset + len(data), len(t))
    data += t + b'\0' * (-len(t) % 4)

with open('tests/games/box.ttf', 'wb') as f:
    f.write(directory + data)
