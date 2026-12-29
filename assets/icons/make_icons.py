#!/usr/bin/env python3
"""Draws Phosphor's icons: the SVG files here are written by this script, and the
.png, .ico and .icns files are rendered from them, with phosphor.res, the resource that
host/console/phosphor.lpr links.

    python assets/icons/make_icons.py [--svg-only]

Rendering wants Pillow and a Chromium browser (Edge or Chrome, headless; name another
with BROWSER). The results are committed: nobody needs this to build Phosphor.
What the parts mean, and when to use which: assets/icons/README.md.
"""
import os
import io
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))

# The phosphors of real tubes, by their registered names.
P1 = ('#B6FFD0', '#2BE57B')      # green: the terminal
P3 = ('#FFD98A', '#FFA62B')      # amber: the cursor, and what the compiler made
P4 = ('#FFFFFF', '#B9D3E6')      # white: the editor
INK = ('#17352A', '#050D0A')     # the glass, unlit
PAPER = ('#FFFFFF', '#DCE9E1')

# The P, in a 1024 box. Its bowl is a tube seen from the front: sides that bulge.
MARK = ('M340 214 C468 200 596 200 664 212 C746 226 782 262 790 330 '
        'C797 392 797 446 790 508 C782 578 746 614 664 628 C606 638 510 640 432 637 '
        'L432 776 Q432 810 398 810 L334 810 Q300 810 300 776 '
        'L300 254 Q300 218 340 214 Z '
        'M432 330 L432 519 C510 523 584 521 632 513 C658 508 668 496 671 470 '
        'C675 436 675 402 671 370 C668 344 658 332 632 328 C584 320 510 322 432 330 Z')
CURSOR = (506, 706, 284, 104, 26)
# Up to 24 pixels the mark fills the tile, and the cursor is a bar of whole pixels.
# Drawn on the grid of a 16-pixel icon: 64 units are one pixel.
MARK_SMALL = ('M256 128 L704 128 Q832 128 832 256 L832 448 Q832 576 704 576 L384 576 L384 832 '
              'Q384 896 320 896 L256 896 Q192 896 192 832 L192 192 Q192 128 256 128 Z '
              'M384 256 L384 448 L640 448 L640 256 Z')
CURSOR_SMALL = (512, 704, 320, 192, 40)


def gradient(name, colours):
    return ('<linearGradient id="%s" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="%s"/><stop offset="1" stop-color="%s"/>'
            '</linearGradient>' % ((name,) + colours))


def glow(colour):
    return ('<radialGradient id="glow" gradientUnits="userSpaceOnUse" cx="545" cy="424" r="470">'
            '<stop offset="0" stop-color="%s" stop-opacity="0.42"/>'
            '<stop offset="0.45" stop-color="%s" stop-opacity="0.14"/>'
            '<stop offset="1" stop-color="%s" stop-opacity="0"/></radialGradient>'
            % (colour, colour, colour))


def rect(box, fill, extra=''):
    return '<rect x="%g" y="%g" width="%g" height="%g" rx="%g" fill="%s"%s/>' % (box + (fill, extra))


def mark(small, light, cursor):
    return ('<path fill-rule="evenodd" fill="%s" d="%s"/>' % (light, MARK_SMALL if small else MARK)
            + rect(CURSOR_SMALL if small else CURSOR, cursor))


def svg(title, defs, body, box='0 0 1024 1024'):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="%s">\n<title>%s</title>\n'
            '<defs>%s</defs>\n%s\n</svg>\n' % (box, title, defs, body))


def tile(title, light, cursor, glass=INK, small=False, lines=True):
    """A program: the tube's glass, lit from inside."""
    defs = gradient('glass', glass) + gradient('light', light) + gradient('cursor', cursor)
    if small:
        return svg(title, defs, rect((0, 0, 1024, 1024, 192), 'url(#glass)')
                   + mark(True, 'url(#light)', 'url(#cursor)'))
    box = (32, 32, 960, 960, 224)
    body = [rect(box, 'url(#glass)')]
    if lines:
        defs += glow(light[1])
        body.append(rect(box, 'url(#glow)'))
        # The raster, behind the light and faint.
        body.append('<g fill="#FFFFFF" fill-opacity="0.035">'
                    + ''.join('<rect x="32" y="%d" width="960" height="14"/>' % y
                              for y in range(256, 770, 40)) + '</g>')
    body.append(rect((38, 38, 948, 948, 218), 'none',
                     ' stroke="#FFFFFF" stroke-opacity="0.14" stroke-width="12"'))
    body.append(mark(False, 'url(#light)', 'url(#cursor)'))
    return svg(title, defs, '\n'.join(body))


def sheet(title, light, cursor, small, bits):
    """A document: a page with the glass on it, and what is written below."""
    defs = (gradient('paper', PAPER) + gradient('glass', INK) + gradient('light', light)
            + gradient('cursor', cursor))
    page = ('<path fill="url(#paper)" stroke="#7E9A8B" stroke-width="%d" d="M224 40 L640 40 '
            'L864 264 L864 920 Q864 984 800 984 L224 984 Q160 984 160 920 L160 104 '
            'Q160 40 224 40 Z"/><path fill="#A9C4B5" d="M640 40 L864 264 L704 264 '
            'Q640 264 640 200 Z"/>' % (32 if small else 14))
    if small:
        body = page + ('<rect x="224" y="352" width="576" height="576" rx="96" fill="url(#glass)"/>'
                       '<g transform="translate(224 352) scale(0.5625)">%s</g>'
                       % mark(True, 'url(#light)', 'url(#cursor)'))
        return svg(title, defs, body)
    body = [page, '<rect x="256" y="312" width="512" height="432" rx="96" fill="url(#glass)"/>',
            '<g transform="translate(256 278) scale(0.5)">%s</g>'
            % mark(False, 'url(#light)', 'url(#cursor)')]
    ink = '#1F6B47' if not bits else '#A8660B'
    if bits:            # bytecode: cells, some set
        for i, on in enumerate((1, 0, 1, 1, 0, 1, 0, 0)):
            body.append(rect((256 + i * 66, 800, 50, 72, 12), ink,
                             '' if on else ' fill-opacity="0.28"'))
    else:               # source: two lines, indented
        body.append(rect((256, 794, 330, 34, 17), ink))
        body.append(rect((334, 858, 400, 34, 17), ink, ' fill-opacity="0.5"'))
    return svg(title, defs, '\n'.join(body))


def wordmark(title, letters, light, cursor):
    """The mark, then the name in strokes of the same width: no font is asked for."""
    s = 'fill="none" stroke="%s" stroke-width="22" stroke-linecap="round" stroke-linejoin="round"' % letters
    x, out = 262, []

    def add(path, advance):
        nonlocal x
        out.append('<path transform="translate(%d 0)" d="%s"/>' % (x, path))
        x += advance

    bowl = 'M0 234 L0 122 Q0 108 14 108 L52 108 C78 108 86 118 86 144 C86 170 78 180 52 180 L0 180'
    h = 'M0 46 L0 180 M0 108 L52 108 Q86 108 86 142 L86 180'
    o = 'M43 108 C8 108 0 114 0 144 C0 174 8 180 43 180 C78 180 86 174 86 144 C86 114 78 108 43 108 Z'
    s_ = 'M76 108 L26 108 Q0 108 0 126 Q0 144 26 144 L52 144 Q78 144 78 162 Q78 180 52 180 L2 180'
    r = 'M0 180 L0 142 Q0 108 34 108 L52 108'
    for path, advance in ((bowl, 122), (h, 122), (o, 122), (s_, 114), (bowl, 122), (h, 122), (o, 122), (r, 56)):
        add(path, advance)
    body = ('<g transform="translate(-20 -6) scale(0.28)">%s</g><g %s>%s</g>'
            % (mark(False, light, cursor), s, ''.join(out)))
    return svg(title, '', body, '0 0 %d 280' % (x + 30))


ICONS = {
    # name: (what it is, large drawing, drawing for 24 pixels and less)
    'phosphor': [tile('Phosphor', P1, P3, small=s) for s in (False, True)],
    'phosphor-program': [tile('A program made with Phosphor', INK[::-1], ('#0B5A34', '#0B5A34'),
                              ('#9CF7BE', '#22C76A'), small=s, lines=False) for s in (False, True)],
    'phosphor-ide': [tile('Phosphor IDE', P4, P1, ('#1D3345', '#060D14'), small=s) for s in (False, True)],
    'phosphor-bas': [sheet('Phosphor BASIC source', P1, P3, s, False) for s in (False, True)],
    'phosphor-pbc': [sheet('Phosphor bytecode', P3, P1, s, True) for s in (False, True)],
}
LOGOS = {
    'mark': svg('Phosphor', '', mark(False, P1[1], P3[1]), '236 150 620 724'),
    'mark-mono': svg('Phosphor', '', mark(False, 'currentColor', 'currentColor'), '236 150 620 724'),
    'logo-on-dark': wordmark('Phosphor', '#EAF7F0', P1[1], P3[1]),
    'logo-on-light': wordmark('Phosphor', '#10281E', '#118A4B', '#D97F06'),
}


def browser():
    for c in (os.environ.get('BROWSER'), shutil.which('google-chrome'), shutil.which('chromium'),
              r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
              r'C:\Program Files\Google\Chrome\Application\chrome.exe',
              '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'):
        if c and os.path.exists(c):
            return c
    sys.exit('make_icons: no Edge or Chrome found; name one with BROWSER')


def render(source, width, height, folder):
    from PIL import Image
    page, shot = os.path.join(folder, 'i.html'), os.path.join(folder, 'i.png')
    with open(page, 'w', encoding='utf-8') as f:
        f.write('<style>*{margin:0}svg{display:block;width:%dpx;height:%dpx}</style>%s'
                % (width, height, source))
    if os.path.exists(shot):
        os.remove(shot)
    subprocess.run([browser(), '--headless=new', '--disable-gpu', '--hide-scrollbars',
                    '--force-device-scale-factor=1', '--default-background-color=00000000',
                    '--user-data-dir=' + os.path.join(folder, 'profile'),
                    '--window-size=%d,%d' % (width, height), '--screenshot=' + shot,
                    'file:///' + page.replace(os.sep, '/')],
                   check=True, timeout=120, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    im = Image.open(shot).convert('RGBA')
    im.load()
    assert im.size == (width, height), im.size
    return im


def write_ico(path, images):
    """PNG for 256 pixels and bitmaps below: the LCL reads a PNG of no other size, and
    an exception on the icon ends every program that opens a window."""
    entries, blobs, at = b'', b'', 6 + 16 * len(images)
    for im in images:
        n = im.width
        if n == 256:
            f = io.BytesIO()
            im.save(f, 'PNG', optimize=True)
            data = f.getvalue()
        else:           # a bitmap, bottom row first, then the mask of what is not drawn
            alpha = im.getchannel('A').tobytes()
            data = struct.pack('<IiiHHIIiiII', 40, n, 2 * n, 1, 32, 0, 0, 0, 0, 0, 0)
            data += im.transpose(1).tobytes('raw', 'BGRA')
            stride = (n + 31) // 32 * 4
            for y in reversed(range(n)):
                bits = sum(1 << (stride * 8 - 1 - x) for x in range(n) if alpha[y * n + x] == 0)
                data += bits.to_bytes(stride, 'big')
        entries += struct.pack('<BBBBHHII', n % 256, n % 256, 0, 0, 1, 32, len(data), at + len(blobs))
        blobs += data
    with open(path, 'wb') as f:
        f.write(struct.pack('<HHH', 0, 1, len(images)) + entries + blobs)


def resource(icons):
    """A .res file with an icon group per name: what windres would make of
    `NAME ICON "file.ico"`, written here so that no compiler is asked for."""
    def entry(kind, name, data):
        ident = struct.pack('<HH', 0xFFFF, name) if isinstance(name, int) \
            else (name + '\0').encode('utf-16-le')
        head = struct.pack('<HH', 0xFFFF, kind) + ident
        head += b'\0' * (-len(head) % 4)
        head += struct.pack('<IHHII', 0, 0x1030 if kind else 0, 0, 0, 0)
        return (struct.pack('<II', len(data), len(head) + 8) + head + data
                + b'\0' * (-len(data) % 4))
    out, number = [entry(0, 0, b'')], 0
    for name, path in icons:
        with open(path, 'rb') as f:
            ico = f.read()
        count = struct.unpack_from('<H', ico, 4)[0]
        group = struct.pack('<HHH', 0, 1, count)
        for i in range(count):
            shape, size, at = struct.unpack_from('<8sII', ico, 6 + 16 * i)
            number += 1
            out.append(entry(3, number, ico[at:at + size]))      # RT_ICON
            group += shape + struct.pack('<IH', size, number)
        out.append(entry(14, name, group))                       # RT_GROUP_ICON
    return b''.join(out)


def main():
    for name, (large, small) in ICONS.items():
        for suffix, text in (('', large), ('-small', small)):
            with open(os.path.join(HERE, name + suffix + '.svg'), 'w', encoding='utf-8', newline='\n') as f:
                f.write(text)
    for name, text in LOGOS.items():
        with open(os.path.join(HERE, name + '.svg'), 'w', encoding='utf-8', newline='\n') as f:
            f.write(text)
    if '--svg-only' in sys.argv[1:]:
        return
    from PIL import Image
    folder = tempfile.mkdtemp(prefix='phosphor-icons-')
    for name, pair in ICONS.items():
        big, tiny = (render(s, 1024, 1024, folder) for s in pair)
        at = lambda n: (tiny if n <= 24 else big).resize(
            (n, n), Image.BOX if n == 16 else Image.LANCZOS)
        at(256).save(os.path.join(HERE, name + '.png'), optimize=True)
        sizes = (16, 20, 24, 32, 40, 48, 64, 128, 256)
        write_ico(os.path.join(HERE, name + '.ico'), [at(n) for n in sizes])
        # A Mac icon leaves a margin around the tile.
        mac = Image.new('RGBA', (1024, 1024))
        mac.paste(big.resize((880, 880), Image.LANCZOS), (72, 72))
        mac.save(os.path.join(HERE, name + '.icns'),
                 append_images=[mac.resize((n, n), Image.LANCZOS) for n in (32, 64, 128, 256, 512)])
    with open(os.path.join(HERE, 'phosphor.res'), 'wb') as f:
        f.write(resource([('MAINICON', os.path.join(HERE, 'phosphor.ico')),
                          ('PROGRAMICON', os.path.join(HERE, 'phosphor-program.ico'))]))
    print('icons written to', HERE, '-- scratch files left in', folder)


if __name__ == '__main__':
    main()
