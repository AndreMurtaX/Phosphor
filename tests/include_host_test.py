#!/usr/bin/env python3
"""`include` through the `phosphor` binary: every door that compiles or reports.

tests/suite/110_include.bas pins what the language does. This pins what the HOST
does with a program made of several files: which file a message names, a .pbc and a
packed executable run far from the sources, the REPL, the terminal debugger, and
the debug protocol, whose frames already carried a `path`.

Usage: include_host_test.py <phosphor binary>
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile

EXE = os.path.abspath(sys.argv[1])
WORK = tempfile.mkdtemp(prefix='phosphor-include-')
ok, bad = 0, []


def check(name, cond, detail=''):
    global ok
    if cond:
        ok += 1
    else:
        bad.append(name)
        print('FAIL  %s   %s' % (name, detail))


def write(name, text):
    path = os.path.join(WORK, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    return path


def run(*args, text='', cwd=WORK):
    p = subprocess.run([EXE] + list(args), input=text.encode(), capture_output=True,
                       cwd=cwd, timeout=60)
    return (p.returncode, p.stdout.decode('utf-8', 'replace').replace('\r', ''),
            p.stderr.decode('utf-8', 'replace').replace('\r', ''))


write('app/lib/math.bas', """rem line 1
function half(n) local r
  r = n / 2
  return r
endfunction
function broken(n) local z
  trace 1 : breakpoint "in the library"
  return n / z
endfunction
""")
MAIN = write('app/main.bas', """include "lib/math.bas"
println half(10)
x = half(6)
println broken(x)
""")
LIB = os.path.join(WORK, 'app', 'lib', 'math.bas')


def same(a, b):
    return os.path.normcase(os.path.normpath(a)) == os.path.normcase(os.path.normpath(b))


# --- a file run, started from another directory --------------------------------
rc, out, err = run('run', MAIN, cwd=tempfile.gettempdir())
check('run: the names are relative to the program, not to the current directory',
      rc == 1 and out == '5\n', repr((rc, out, err)))
lines = err.strip().split('\n')
check('run: a breakpoint statement names the included file',
      len(lines) == 2 and lines[0].startswith('phosphor: ') and
      'math.bas:7: breakpoint: ' in lines[0], repr(err))
check('run: and so does the error', len(lines) == 2 and
      'math.bas:8: division by zero' in lines[1], repr(err))

# --- bytecode and a packed program ----------------------------------------------
pbc = os.path.join(WORK, 'out', 'main.pbc')
os.makedirs(os.path.dirname(pbc))
rc, out, err = run('compile', MAIN, pbc)
check('compile: ok', rc == 0, err)
shutil.move(os.path.join(WORK, 'app'), os.path.join(WORK, 'app-moved'))
rc, out, err = run('run', pbc)
check('pbc: runs without the sources and still names the file',
      rc == 1 and out == '5\n' and 'math.bas:8: division by zero' in err, repr((rc, out, err)))
with open(pbc, 'rb') as f:
    data = f.read()
check('pbc: a program with includes is format 2', data[3] == 2, str(data[:5]))
check('pbc: and carries no path of this machine', WORK.encode() not in data)
cut = os.path.join(WORK, 'out', 'cut.pbc')
with open(cut, 'wb') as f:
    f.write(data[:-3])
rc, out, err = run('run', cut)
check('pbc: one cut inside the file names is refused', rc == 1 and out == '', repr((rc, out, err)))
plain = write('plain.bas', 'println 1\n')
rc, _, err = run('compile', plain, os.path.join(WORK, 'out', 'plain.pbc'))
with open(os.path.join(WORK, 'out', 'plain.pbc'), 'rb') as f:
    check('pbc: a program without includes is still format 1', f.read()[3] == 1)
packed = os.path.join(WORK, 'out', 'app.exe')
rc, _, err = run('pack', pbc, packed)
check('pack: ok', rc == 0, err)
p = subprocess.run([packed], stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
check('pack: runs', p.stdout.replace(b'\r', b'') == b'5\n', repr((p.returncode, p.stdout, p.stderr)))
shutil.move(os.path.join(WORK, 'app-moved'), os.path.join(WORK, 'app'))

# --- the sandbox ------------------------------------------------------------------
secret = write('secret.txt', 'not basic at all\n')
write('cage/peek.bas', 'include "../secret.txt"\n')
rc, out, err = run('--sandbox', os.path.join(WORK, 'cage'), os.path.join(WORK, 'cage', 'peek.bas'))
check('sandbox: a file outside is refused, and nothing of it is shown',
      rc == 1 and 'outside the sandbox' in err and 'basic' not in err.replace('peek.bas', ''),
      repr((rc, out, err)))

# --- the REPL -----------------------------------------------------------------------
write('repl/one.bas', 'println "loaded"\nfunction one()\n  return 1\nendfunction\n')
rc, out, err = run(text='include "one.bas"\nprintln one() + 1\nprintln one() + 2\n',
                   cwd=os.path.join(WORK, 'repl'))
check('repl: the file runs once and its function stays',
      out.count('loaded') == 1 and '\n' in out and '2\n' in out and '3\n' in out,
      repr((rc, out, err)))
write('repl/open.bas', 'if 1 = 1 then\n')
rc, out, err = run(text='include "open.bas"\nprintln "next"\n', cwd=os.path.join(WORK, 'repl'))
check('repl: an included file left open is an error, not a wait for more lines',
      'next' in out and 'without a matching' in out + err, repr((rc, out, err)))

# A bracket open where an included file ends is named there, on the line it is on: what
# follows in the main file is not its closer.
for tail in ('max(1,', 'max(', '(1 +', 'max(1,2', '(1 + abs('):
    for end in ('\n', ''):
        write('app/open.bas', 'println 1\nx = ' + tail + end)
        write('app/opener.bas', 'include "open.bas"\nprintln 2\n')
        rc, out, err = run('run', os.path.join(WORK, 'app', 'opener.bas'))
        check('a bracket open at the end of an included file: ' + tail + repr(end),
              rc != 0 and "open.bas:2: '('" in err and 'without a matching' in err, repr((rc, err)))
write('app/open.bas', 'println 1\ntype p\n a@ = {"k": 1,\n')
rc, out, err = run('run', os.path.join(WORK, 'app', 'opener.bas'))
check('a brace open in a default, at the end of an included file',
      rc != 0 and "open.bas:3: '{'" in err, repr((rc, err)))


# --- the terminal debugger ------------------------------------------------------------
rc, out, err = run('debug', '--break', '3', MAIN, text='s\ns\nw\nl\nq\n')
check('debug: stepping into the library shows its name and its text',
      'at main.bas:3 ' in err and 'at math.bas:3 ' in err and '3 |   r = n / 2' in err, err)
check('debug: the stack names the file of each frame',
      'half()   line 4 of lib/math.bas' in err or 'half()   line 3 of lib/math.bas' in err, err)


# --- the protocol ------------------------------------------------------------------------
class Editor(object):
    def __init__(self, path):
        srv = socket.socket()
        srv.bind(('127.0.0.1', 0))
        srv.listen(1)
        srv.settimeout(20)
        self.proc = subprocess.Popen(
            [EXE, 'debug', '--port', str(srv.getsockname()[1]), path],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.conn, _ = srv.accept()
        srv.close()
        self.conn.settimeout(20)
        self.file = self.conn.makefile('rb')
        self.seq = 0
        self.events = []

    def ask(self, cmd, **kw):
        self.seq += 1
        kw.update(seq=self.seq, cmd=cmd)
        self.conn.sendall((json.dumps(kw) + '\n').encode())
        while True:
            m = json.loads(self.file.readline())
            if m.get('seq') == self.seq:
                return m
            self.events.append(m)

    def event(self, name):
        while True:
            for i, m in enumerate(self.events):
                if m.get('event') == name:
                    return self.events.pop(i)
            self.events.append(json.loads(self.file.readline()))


e = Editor(MAIN)
try:
    e.ask('initialize')
    r = e.ask('setBreakpoints', path=MAIN, lines=[3, 99])
    check('protocol: the program\'s own marks', r.get('lines') == [3], str(r))
    r = e.ask('setBreakpoints', path=LIB, lines=[1, 3, 4], conditions=['', '', 'n = 6'])
    check('protocol: an included file\'s marks bind by its own lines', r.get('lines') == [3, 4], str(r))
    r = e.ask('setBreakpoints', path=plain, lines=[1])
    check('protocol: a file the program does not include binds nothing', r.get('lines') == [], str(r))
    e.ask('launch')
    m = e.event('stopped')
    check('protocol: a stop in the library says its path and line',
          same(m['path'], LIB) and m['line'] == 3, str(m))
    r = e.ask('stackTrace')
    places = [(os.path.basename(f['path']), f['line']) for f in r['frames']]
    check('protocol: each frame names its own file', places == [('math.bas', 3), ('main.bas', 2)], str(r))
    r = e.ask('evaluate', expr='n + 1', frame=0)
    check('protocol: an expression is evaluated in a program with includes', r.get('ok'), str(r))
    e.ask('continue')
    m = e.event('stopped')
    check('protocol: the marks of the main file were not replaced by the library\'s; '
          'and a condition on a library line that is false does not stop',
          same(m['path'], MAIN) and m['line'] == 3, str(m))
    r = e.ask('setBreakpoints', path=LIB, lines=[4], conditions=['n = 6'])
    e.ask('continue')
    m = e.event('stopped')
    check('protocol: a condition on a library line that is true stops there',
          same(m['path'], LIB) and m['line'] == 4, str(m))
    e.ask('continue')
    m = e.event('trace')
    check('protocol: a BREAKPOINT statement', same(m['path'], LIB) and m['line'] == 7, str(m))
    m = e.event('stopped')
    check('protocol: the fault', m['reason'] == 'exception' and same(m['path'], LIB) and
          m['line'] == 8, str(m))
    e.event('exited')
finally:
    e.conn.close()
    try:
        e.proc.communicate(timeout=20)
    except subprocess.TimeoutExpired:
        e.proc.kill()

print('PASS %d   FAIL %d' % (ok, len(bad)))
sys.exit(1 if bad else 0)
