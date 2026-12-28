#!/usr/bin/env python3
"""`phosphor profile`: the counts are the program's, and its output is untouched.

The runs of each line are worked out by hand below from what the program says; the
milliseconds are not asserted, because they are a machine's.

Usage: profile_test.py <phosphor binary>
"""
import os
import re
import subprocess
import sys
import tempfile

EXE = os.path.abspath(sys.argv[1])
WORK = tempfile.mkdtemp(prefix='phosphor-profile-')
ok, bad = 0, 0


def check(name, cond, detail=''):
    global ok, bad
    if cond:
        ok += 1
    else:
        bad += 1
        print('FAIL  %s   %s' % (name, detail))


def write(name, text):
    path = os.path.join(WORK, name)
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    return path


def run(*args):
    p = subprocess.run([EXE] + list(args), stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
    return (p.returncode, p.stdout.decode().replace('\r', ''),
            p.stderr.decode('utf-8', 'replace').replace('\r', ''))


ROW = re.compile(r'^ +([0-9.]+) +([0-9]+) +([0-9]+) +([0-9]+)  ([^:]+):([0-9]+)(?:  (.*))?$', re.M)


def rows(err):
    return {(f, int(ln)): (int(steps), int(runs), text or '', float(pct))
            for pct, steps, runs, ms, f, ln, text in ROW.findall(err)}


write('lib.bas', 'function twice(n)\n  return n * 2\nendfunction\n')
MAIN = write('app.bas', '''include "lib.bas"
for i = 1 to 10
  for k = 1 to 5
    t = t + twice(k)
  next
next
if t = 0 then
  println "never"
endif
println t; " "; paramstr$(1)
''')

rc, out, err = run('profile', MAIN, 'word')
r = rows(err)
check('the program runs as it always does', rc == 0 and out == '300 word\n', repr((rc, out, err)))
# 10 passes of the outer loop, 5 of the inner in each: 50.
check('the inner statement ran 50 times', r[('app.bas', 4)][1] == 50, err)
check('the function in the included file ran 50 times', r[('lib.bas', 2)][1] == 50, err)
check('a line that ran once', r[('app.bas', 10)][1] == 1, err)
check('a line that never ran is not listed', ('app.bas', 8) not in r, err)
check('the text of each line is that of its own file',
      r[('lib.bas', 2)][2] == 'return n * 2' and r[('app.bas', 4)][2] == 't = t + twice(k)', err)
total = int(re.search(r'profile: ([0-9]+) instructions', err).group(1))
check('the lines add up to the total', sum(v[0] for v in r.values()) == total, err)
order = [int(m[1]) for m in ROW.findall(err)]
check('dearest first', order == sorted(order, reverse=True), err)
again = rows(run('profile', MAIN, 'word')[2])
check('the counts are the same every time', {k: v[:2] for k, v in again.items()} ==
      {k: v[:2] for k, v in r.items()})

pbc = os.path.join(WORK, 'app.pbc')
run('compile', MAIN, pbc)
rc, out, err = run('profile', pbc)
check('a .pbc has the same counts', {k: v[:2] for k, v in rows(err).items()} ==
      {(k[0].replace('app.bas', 'app.pbc'), k[1]): v[:2] for k, v in r.items()}, err)

rc, out, err = run('profile', '--top', '1', MAIN)
check('--top says what it left out', 'cheaper lines' in err and
      ROW.findall(err)[0][5] in ('3', '4'), err)

FAILS = write('fails.bas', 'x = 1\nprintln 1 / 0\n')
rc, out, err = run('profile', FAILS)
check('a program that fails is still profiled, and still fails',
      rc == 1 and ('fails.bas', 1) in rows(err) and 'fails.bas:2: division by zero' in err, repr((rc, err)))
rc, out, err = run('profile', write('syntax.bas', 'if\n'))
check('one that does not compile has only its error', rc == 1 and 'profile:' not in err, err)
rc, out, err = run('profile')
check('no file is a usage error, not a REPL', rc == 2 and 'which file' in err, err)
rc, out, err = run('profile', '--top', 'x', MAIN)
check('--top wants a number', rc == 2, err)
rc, out, err = run('run', MAIN)
check('an ordinary run reports nothing', err == '', err)

print('PASS %d   FAIL %d' % (ok, bad))
sys.exit(1 if bad else 0)
