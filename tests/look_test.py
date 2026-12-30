#!/usr/bin/env python3
"""look_test.py [phosphor] -- `phosphor look`, on any of the three systems.

Each case runs the built host on a program of tests/look and asks what it said, how it
ended, and the colour of a place in a picture. On Linux a window needs a display: run it
under xvfb-run. Exit 0: all of them. A window that shows, or takes the keyboard, is asked
only on Windows and macOS, where the system tells which one has it.
"""
import atexit
import os
import struct
import subprocess
import sys
import tempfile
import time
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOST = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(
    ROOT, 'bin', 'phosphor.exe' if os.name == 'nt' else 'phosphor')
failed = 0


def check(what, good, more=''):
    global failed
    print(('PASS  ' if good else 'FAIL  ') + what + ('' if good else '  -- ' + str(more)))
    failed += not good


class Png:
    """8 bits, RGB or RGBA, not interlaced: what the host writes."""

    def __init__(self, path):
        data = open(path, 'rb').read()
        assert data[:8] == b'\x89PNG\r\n\x1a\n', path
        at, packed = 8, b''
        while at < len(data):
            size, kind = struct.unpack('>I4s', data[at:at + 8])
            body = data[at + 8:at + 8 + size]
            if kind == b'IHDR':
                self.w, self.h, depth, colour, _, _, laced = struct.unpack('>IIBBBBB', body)
                assert depth == 8 and colour in (2, 6) and not laced, (depth, colour, laced)
                self.n = 3 if colour == 2 else 4
            elif kind == b'IDAT':
                packed += body
            at += size + 12
        raw, wide, n = zlib.decompress(packed), self.w * self.n, self.n
        self.rows, before = [], bytearray(wide)
        for y in range(self.h):
            how, row = raw[y * (wide + 1)], bytearray(raw[y * (wide + 1) + 1:(y + 1) * (wide + 1)])
            for i in range(wide):
                a, b = row[i - n] if i >= n else 0, before[i]
                c = before[i - n] if i >= n else 0
                if how == 1:
                    add = a
                elif how == 2:
                    add = b
                elif how == 3:
                    add = (a + b) // 2
                elif how == 4:
                    p = a + b - c
                    add = min((abs(p - a), 0, a), (abs(p - b), 1, b), (abs(p - c), 2, c))[2]
                else:
                    add = 0
                row[i] = (row[i] + add) & 255
            self.rows.append(row)
            before = row

    def at(self, x, y):
        return tuple(self.rows[y][x * self.n:x * self.n + 3])


def look(program, *words):
    folder = tempfile.mkdtemp(prefix='look-')
    began = time.time()
    p = subprocess.run([HOST, 'look', program, '--to', folder, *words], stdin=subprocess.DEVNULL,
                       capture_output=True, timeout=120)
    said = p.stderr.decode('utf-8', 'replace').replace('\r\n', '\n')
    out = p.stdout.decode('utf-8', 'replace').replace('\r\n', '\n')
    pics = []
    for name in sorted(os.listdir(folder)):
        pics.append(Png(os.path.join(folder, name)))
        os.remove(os.path.join(folder, name))
    os.rmdir(folder)
    return p.returncode, said, out, pics, time.time() - began


def near(a, b):
    return all(abs(p - q) < 60 for p, q in zip(a, b))


def made(text):
    f = tempfile.NamedTemporaryFile('w', suffix='.bas', delete=False)
    f.write(text)
    f.close()
    atexit.register(os.remove, f.name)
    return f.name


def front():
    if os.name == 'nt':
        import ctypes
        return ctypes.windll.user32.GetForegroundWindow()
    if sys.platform == 'darwin':
        return subprocess.run(['lsappinfo', 'front'], capture_output=True).stdout
    return None


BLUE, RED, BLACK = (0, 0, 255), (255, 0, 0), (0, 0, 0)
GAME, WINDOW, DRAWN, MODAL = (os.path.join(ROOT, 'tests', 'look', n) for n in ('game.bas', 'window.bas', 'drawn.bas', 'modal.bas'))

def games():
    code, said, out, pics, _ = look(GAME, '--do', 'wait 0.5; picture; key right 0.5; picture; click 5 5; picture')
    check('a game: exit 0', code == 0, (code, said))
    check('  three pictures of its size', [(p.w, p.h) for p in pics] == [(160, 120)] * 3, said)
    if len(pics) == 3:
        check('  before: blue, at 10', pics[0].at(12, 60) == BLUE and pics[0].at(35, 60) == BLACK, pics[0].at(12, 60))
        check('  half a second of a key: 30 to the right', pics[1].at(39, 60) == BLACK and pics[1].at(41, 60) == BLUE
              and pics[1].at(59, 60) == BLUE and pics[1].at(61, 60) == BLACK)
        check('  a click: red', pics[2].at(45, 60) == RED, pics[2].at(45, 60))
    check('  it says each', 'look: 1.png, "Square", 160 by 120\n' in said, said)
    check('  the program was ended', 'never here' not in out, out)
    code, said, out, pics, _ = look(GAME, '--do', 'wait 9', '--for', '1')
    check('--for ends a game too, and says where', code == 1 and 'at step 1' in said, (code, said))


before = front()
if any(os.path.exists(os.path.join(os.path.dirname(HOST), n)) for n in ('SDL3.dll', 'libSDL3.so.0', 'SDL3.framework')):
    games()
else:
    print('SKIP  a game  (SDL is not in bin/: scripts/get-sdl)')

# Where the client area begins: the title is in the picture on two of the systems.
code, said, out, pics, _ = look(DRAWN, '--do', 'wait 0.3; picture')
top = None
if code == 0 and len(pics) == 1:
    p = pics[0]
    top = next((y for y in range(p.h) if near(p.at(5, y), RED)), None)
check('a window that draws: exit 0, and its red is there', top is not None, (code, said))
top = top or 0

code, said, out, pics, _ = look(WINDOW, '--do', 'wait 0.3; click 60 %d; type ol\u00e1; key f5; click 60 %d; picture'
                                % (top + 70, top + 25))
check('a window: exit 0', code == 0, (code, said))
check('  the words, the click and the message', 'look: a message said "You typed ol\u00e1", and got OK' in said, said)
check('  the key', 'key 116\n' in out, out)
check('  the handler ran to its end', 'pressed\n' in out, out)
check('  its picture', len(pics) == 1 and '"Hello"' in said, said)

code, said, out, pics, _ = look(MODAL, '--for', '10', '--do',
                                'wait 0.3; click 60 %d; wait 0.3; picture; click 60 %d; wait 0.3; picture' % (top + 25, top + 25))
check('a window that waits for another: exit 0', code == 0, (code, said))
check('  the second is pictured, and then the first', '1.png, "Second"' in said and '2.png, "First"' in said, said)
check('  it was closed with its button', 'answer 1\n' in out, out)
if before is not None:
    check('nothing took the front', front() == before)

code, said, out, pics, took = look(made('while 1 = 1\nend while\n'), '--for', '2')
check('an endless program ends at --for', code == 1 and 'stopped after 2 s; it showed no window' in said and took < 20,
      (code, said, took))
code, said, out, pics, _ = look(made('println "hi"\nx = 1 / 0\n'))
check('a program with an error ends with its own code', code == 1 and out == 'hi\n' and
      'division by zero' in said and 'showed no window' in said, (code, out, said))
code, said, out, pics, _ = look(GAME, '--do', 'jump')
check('a step that is none is refused before anything runs', code == 2 and 'not "jump"' in said and not pics, (code, said))
code, said, out, pics, _ = look(GAME, '--do', 'key nosuch')
check('  and so is a key', code == 2, (code, said))

print('%s' % ('all green' if not failed else '%d failed' % failed))
sys.exit(1 if failed else 0)
