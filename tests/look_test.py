#!/usr/bin/env python3
"""look_test.py [phosphor] -- `phosphor look`, on any of the three systems.

Each case runs the built host on a program of tests/look and asks what it said, how it
ended, and the colour of a place in a picture. On Linux a window needs a display: run it
under xvfb-run. Exit 0: all of them. Whether a window shows, or takes the keyboard, is
asked of the system on Windows and macOS, and of the display that xvfb-run made on Linux.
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

UNSEEN = 'xvfb-run' in os.environ.get('XAUTHORITY', '')


class Display:
    '''What another program sees and can have while this one is looked at. Only under xvfb-run:
    it asks for the keyboard, and of a desktop that would be the one of the person.'''
    def __enter__(self):
        self.said, self.stop, self.x = 'not under xvfb-run', False, None
        if not UNSEEN:
            return self
        import ctypes
        import threading
        x = self.x = ctypes.CDLL('libX11.so.6')
        x.XOpenDisplay.restype = x.XDefaultRootWindow.restype = x.XGetImage.restype = ctypes.c_void_p
        x.XGetPixel.restype = ctypes.c_ulong
        self.d = ctypes.c_void_p(x.XOpenDisplay(None))
        self.root = ctypes.c_ulong(x.XDefaultRootWindow(self.d))
        self.taken = self.looks = 0
        # The keyboard of the person, in a window of theirs.
        now = ctypes.c_ulong(0)
        x.XCreateSimpleWindow.restype = ctypes.c_ulong
        self.theirs = ctypes.c_ulong(x.XCreateSimpleWindow(self.d, self.root, 400, 300, 50, 50, 0, now, now))
        x.XMapWindow(self.d, self.theirs)
        x.XSync(self.d, 0)
        x.XSetInputFocus(self.d, self.theirs, 0, now)
        x.XSync(self.d, 0)
        self.before = self.pixels()
        self.changed = False
        self.thread = threading.Thread(target=self.watch)
        self.thread.start()
        return self

    def pixels(self):
        import ctypes
        i = ctypes.c_void_p(self.x.XGetImage(self.d, self.root, 0, 0, 320, 240, ctypes.c_ulong(0xFFFFFFFF), 2))
        r = [self.x.XGetPixel(i, a, b) for a in range(0, 320, 8) for b in range(0, 240, 8)]
        self.x.XDestroyImage(i)
        return r

    def watch(self):
        import ctypes
        while not self.stop:
            self.changed = self.changed or self.pixels() != self.before
            self.looks += 1
            has, how = ctypes.c_ulong(0), ctypes.c_int(0)
            self.x.XGetInputFocus(self.d, ctypes.byref(has), ctypes.byref(how))
            self.taken += has.value != self.theirs.value
            time.sleep(0.01)
            if self.looks % 30:
                continue
            # Seldom: what this one takes, a list cannot, and then it does not open.
            now = ctypes.c_ulong(0)
            if self.x.XGrabKeyboard(self.d, self.root, 0, 1, 1, now) != 0:
                self.taken += 1
            self.x.XUngrabKeyboard(self.d, now)
            if self.x.XGrabPointer(self.d, self.root, 0, 0, 1, 1, ctypes.c_ulong(0), ctypes.c_ulong(0), now) != 0:
                self.taken += 1
            self.x.XUngrabPointer(self.d, now)
            self.x.XFlush(self.d)

    def __exit__(self, *what):
        pass

    def untouched(self):
        if self.x is None:
            return True
        self.stop = True
        self.thread.join()
        self.said = '%d looks, %d taken, changed %s' % (self.looks, self.taken, self.changed)
        return self.looks > 60 and self.taken == 0 and not self.changed


def games():
    seen = []
    for work in ('', 'processmessages()\npause(0.005)\n'):
        code, said, out, pics, _ = look(made(
            'g@ = game_open@("Held", 90, 60)\nn = 0\nh = 0\nwhile game_step?(g@)\n' + work +
            'n = n + 1\nif key_down?("a") then\nh = h + 1\nend if\nprintln str$(n) + " " + str$(h)\nend while\n'),
            '--do', 'wait 0.5; key a 0.5; picture')
        seen.append((code, len(pics), out.split('\n')[-2:]))
    check('a game that answers its windows has the same steps', seen[0] == seen[1] and seen[0][:2] == (0, 1), (said, seen))
    seen = []
    for work in ('', 'for i = 1 to 400000\nk = k + i\nnext\n'):
        code, said, out, pics, _ = look(made(
            'g@ = game_open@("Delta", 90, 60)\nx = 0\nwhile game_step?(g@)\n' + work +
            'x = x + game_delta(g@)\nprintln str$(int(x * 60 + 0.5))\nend while\n'), '--do', 'wait 0.5; wait 0.1')
        seen.append(out.split()[:20])
    check('a step is a sixtieth of a second on any machine', code == 0 and seen[0] == seen[1] and
          seen[0][-1:] == ['20'], (code, said, seen))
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
    slow = made('g@ = game_open@("Slow", 90, 60)\nwhile game_step?(g@)\npause(0.2)\nend while\n')
    code, said, out, pics, _ = look(slow, '--do', 'wait 1', '--for', '2')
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

code, said, out, pics, _ = look(GAME, '--do', 'wait nan')
check('  and what is no number', code == 2, (code, said))
for steps in ('type a\x16b', 'type a\x03b', 'type a\x7fb', 'wait 20; key left 11', 'wait 29.5; picture', 'wait 20' + '; key a' * 50):
    code, said, out, pics, _ = look(GAME, '--do', steps)
    check('  and %r' % steps, code == 2 and 'phosphor look: ' in said, (code, said))
code, said, out, pics, _ = look('nosuch.bas')
check('a program that is not there ends with 2', code == 2 and 'file not found' in said, (code, said))
FORM = 'f@ = form@("x", 200, 100)\nform_show@(f@)\n'
code, said, out, pics, _ = look(made(FORM + 'while 1 = 1\nend while\n'), '--for', '2')
check('a window that never answers is said to be one', code == 1 and 'its window did not answer' in said, (code, said))
code, said, out, pics, _ = look(made(FORM + 'x = 1 / 0\n'))
check('  and so is one that was there before an error', code == 1 and 'before step 1' in said, (code, said))
code, said, out, pics, _ = look(made('println "[" + pastetext$() + "]"\nx$ = copytext$("mine")\nprintln pastetext$()\n'
                                     'println os_name$()\n'))
if sys.platform == 'win32':
    import ctypes
    changes = ctypes.windll.user32.GetClipboardSequenceNumber
    before = changes()
    subprocess.run([HOST, '--no-clipboard', made('x$ = copytext$("gone")\n')], stdin=subprocess.DEVNULL)
    look(made('x$ = copytext$("gone")\n'))
    check('the clipboard of the person is not touched', changes() == before)
p = subprocess.run([HOST, made('println "[" + pastetext$() + "]"\n'), '--no-clipboard'], stdin=subprocess.DEVNULL,
                   capture_output=True, text=True)
check('--no-clipboard is taken after the file too', (p.returncode, p.stdout) == (0, '[]\n'), (p.returncode, p.stdout, p.stderr))
check('the clipboard is one of its own', out.startswith('[]\nmine\n'), (code, said, out))
# X11 by name: GTK takes the session of the person before the display it is given.
GTK = ("import os\nos.environ['GDK_BACKEND'] = 'x11'\nimport gi\ngi.require_version('Gtk', '3.0')\nfrom gi.repository import Gtk, Gdk\n"
       "c = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)\n")
if UNSEEN and subprocess.run(
        [sys.executable, '-c', GTK], capture_output=True).returncode == 0:
    # Only where the clipboard is nobody's.
    holder = subprocess.Popen([sys.executable, '-c', GTK + "c.set_text('of the person', -1)\nGtk.main()\n"])
    time.sleep(2)
    code, said, out, pics, _ = look(made(FORM + 'println "[" + pastetext$() + "]"\nx$ = copytext$("gone")\napp_run()\n'),
                                    '--do', 'wait 1')
    check('  what a person copied is not read', out == '[]\n', (code, said, out))
    p = subprocess.run([HOST, '--no-clipboard', made('println "[" + pastetext$() + "]"\nx$ = copytext$("gone")\n')],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True)
    check('  nor by a run with --no-clipboard', p.stdout == '[]\n', p.stdout)
    left = subprocess.run([sys.executable, '-c', GTK + "print(c.wait_for_text())\n"], capture_output=True, text=True).stdout
    check('  and stays there', left == 'of the person\n', left)
    holder.kill()
COMBO = ('f@ = form@("Combo", 300, 200)\nc@ = combobox@(f@)\ncontrol_bounds@(c@, 10, 10, 200, 40)\n'
         'for i = 1 to 6\nz@ = combo_add@(c@, "choice " + str$(i))\nnext\n'
         'combo_onchange@(c@, "chose")\nform_show@(f@)\napp_run()\nend\n'
         'function chose(sender@)\nprintln "at " + str$(combo_itemindex(c@))\nend function\n')
with Display() as display:
    code, said, out, pics, _ = look(made(COMBO), '--do', 'wait 0.5; click 195 %d; wait 1; key down; key down; key enter; wait 0.3; picture' % (top + 15))
    check('a combo box is chosen from', code == 0 and out == 'at 1\nat 2\n', (code, said, out))
    check('  and nothing of it is on the screen, nor takes the keyboard', display.untouched(), display.said)

print('%s' % ('all green' if not failed else '%d failed' % failed))
sys.exit(1 if failed else 0)
