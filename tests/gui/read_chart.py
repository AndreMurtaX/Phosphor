#!/usr/bin/env python3
"""Is the chart on the screen black on white? scripts/test-gui.sh asks, with a chart shown
on a desktop whose theme writes light letters on dark.

A chart has white paper always. Until 2026-12-29 its ink was the theme's, and on Ubuntu's
dark one the title and the numbers were white on white, and the names stood in a dark box,
with every test green: drawn on a bitmap, as the tests do it, the same letters are black.
So this one reads the screen (libX11 through ctypes: python3 is all it needs).

read_chart.py <the theme's dark, as rrggbb>     exit 0: black on white; 1: it is not
"""
import ctypes as C
import sys
import time


class XImage(C.Structure):
    _fields_ = [(n, C.c_int) for n in ('width', 'height', 'xoffset', 'format')] + \
               [('data', C.c_void_p)] + \
               [(n, C.c_int) for n in ('byte_order', 'unit', 'bit_order', 'pad', 'depth',
                                       'bytes_per_line', 'bits_per_pixel')]


def screen(x, display):
    """The rows of the whole screen, each a tuple of 0xRRGGBB."""
    root = x.XDefaultRootWindow(display)
    wide, high = x.XDisplayWidth(display, 0), x.XDisplayHeight(display, 0)
    image = x.XGetImage(display, root, 0, 0, wide, high, C.c_ulong(0xFFFFFFFF), 2)
    if not image or image.contents.bits_per_pixel != 32:
        sys.exit('read_chart: this screen is not one of 32 bits a pixel')
    i = image.contents
    row = C.c_uint32 * wide
    rows = [[p & 0xFFFFFF for p in row.from_address(i.data + y * i.bytes_per_line)]
            for y in range(high)]
    x.XDestroyImage(image)
    return rows


def main():
    theme = int(sys.argv[1], 16)
    x = C.CDLL('libX11.so.6')
    x.XOpenDisplay.restype = C.c_void_p
    x.XDefaultRootWindow.restype = C.c_ulong
    x.XGetImage.restype = C.POINTER(XImage)
    for f in (x.XDefaultRootWindow, x.XCloseDisplay):
        f.argtypes = [C.c_void_p]
    for f in (x.XDisplayWidth, x.XDisplayHeight):
        f.argtypes = [C.c_void_p, C.c_int]
    x.XGetImage.argtypes = [C.c_void_p, C.c_ulong] + [C.c_int] * 4 + [C.c_ulong, C.c_int]
    display = x.XOpenDisplay(None)
    if not display:
        sys.exit('read_chart: no display')
    # The window takes a moment to come, and a moment more to be painted.
    white, before = 0, -1
    for _ in range(60):
        time.sleep(0.25)
        rows = screen(x, display)
        white = sum(r.count(0xFFFFFF) for r in rows)
        if white > 100000 and white == before:
            break
        before = white
    else:
        sys.exit('read_chart: no white paper came to the screen in 15 s')
    lines = [y for y, r in enumerate(rows) if r.count(0xFFFFFF) > 100]
    left = min(r.index(0xFFFFFF) for r in (rows[y] for y in lines))
    right = max(len(r) - r[::-1].index(0xFFFFFF) for r in (rows[y] for y in lines))
    paper = [p for r in rows[lines[0]:lines[-1] + 1] for p in r[left:right]]
    ink = sum(1 for p in paper if p >> 16 < 48 and (p >> 8 & 255) < 48 and p & 255 < 48
              and p != theme)
    box = paper.count(theme)
    print('paper %d, ink %d, of the theme\'s dark %d' % (white, ink, box))
    return 0 if ink > 300 and box < 50 else 1


if __name__ == '__main__':
    sys.exit(main())
