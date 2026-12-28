#!/usr/bin/env python3
"""Time the programs in benchmarks/ and check what they answer.

    python scripts/bench.py                     the built bin/phosphor
    python scripts/bench.py --runs 9            best of nine instead of five
    python scripts/bench.py --against OLD.exe   the same programs on another build
    python scripts/bench.py --python            CPython on the same algorithms

THE NUMBER IS THE BEST RUN, less the best run of an empty program, in
milliseconds: other work on the machine can only make a run slower, and starting
the process is not what is being measured. NOTHING HERE IS A THRESHOLD. A fixed
bar on an unknown machine is red at random, so no runner calls this; the exit
code reports a wrong answer or a failed run and never a slow one.
"""
import argparse
import os
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'benchmarks')

PYTHON = {
    'loop': """
s = 0
for i in range(1, 3000001):
    s = s + i % 7
print(s)
""",
    'calls': """
def fib(n):
    if n < 2: return n
    return fib(n - 1) + fib(n - 2)
print(fib(28))
""",
    'floats': """
t = 0
for y in range(150):
    for x in range(150):
        cr = x / 75.0 - 1.5
        ci = y / 75.0 - 1.0
        zr = zi = 0.0
        k = 0
        while k < 100 and zr * zr + zi * zi < 4.0:
            nr = zr * zr - zi * zi + cr
            zi = 2.0 * zr * zi + ci
            zr = nr
            k = k + 1
        t = t + k
print(t)
""",
    'arrays': """
n = 1000000
a = [0] * (n + 1)
c = 0
for i in range(2, n + 1):
    if a[i] == 0:
        c = c + 1
        j = i + i
        while j <= n:
            a[j] = 1
            j = j + i
print(c)
""",
    'records': """
class Obj:
    __slots__ = ('x', 'y', 'dx', 'dy')
    def __init__(self, x, y):
        self.x, self.y, self.dx, self.dy = x, y, 1, 0.5
a = [Obj(i, i) for i in range(1, 1001)]
hits = 0
for f in range(1000):
    for i in range(1000):
        o = a[i]
        o.x += o.dx
        o.y += o.dy
        if o.x > 1500: hits += 1
print(hits)
""",
    'records': """
class Obj:
    __slots__ = ('x', 'y', 'dx', 'dy')
    def __init__(self, x, y):
        self.x, self.y, self.dx, self.dy = x, y, 1, 0.5
a = [Obj(i, i) for i in range(1, 1001)]
hits = 0
for f in range(1000):
    for i in range(1000):
        o = a[i]
        o.x += o.dx
        o.y += o.dy
        if o.x > 1500: hits += 1
print(hits)
""",
    'records': """
class Obj:
    __slots__ = ('x', 'y', 'dx', 'dy')
    def __init__(self, x, y):
        self.x, self.y, self.dx, self.dy = x, y, 1, 0.5
a = [Obj(i, i) for i in range(1, 1001)]
hits = 0
for f in range(1000):
    for i in range(1000):
        o = a[i]
        o.x += o.dx
        o.y += o.dy
        if o.x > 1500: hits += 1
print(hits)
""",
    'strings': """
t = "the quick brown fox jumps over the lazy dog"
d = {}
for r in range(4000):
    for i in range(len(t)):
        c = t[i:i + 1]
        d[c] = d.get(c, 0) + 1
print(d["o"])
""",
}


def programs():
    with open(os.path.join(DIR, 'manifest.txt'), encoding='utf-8') as f:
        for line in f:
            line = line.split('#')[0].strip()
            if line:
                name, want = line.split('|')
                yield name, want


def best(cmd, want, runs):
    """The fastest of `runs`, in ms; None after saying what went wrong."""
    least = None
    for _ in range(runs):
        start = time.perf_counter()
        try:
            p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True,
                               text=True, timeout=120)
        except (OSError, subprocess.TimeoutExpired) as e:
            print('FAIL  %s: %s' % (' '.join(cmd), e))
            return None
        took = (time.perf_counter() - start) * 1000
        if p.returncode != 0 or p.stdout.strip() != want:
            print('FAIL  %s: exit %d, printed %r, wanted %r %s'
                  % (' '.join(cmd), p.returncode, p.stdout.strip(), want, p.stderr.strip()))
            return None
        least = took if least is None else min(least, took)
    return least


def main():
    ap = argparse.ArgumentParser(description='time the programs in benchmarks/')
    ap.add_argument('--runs', type=int, default=5)
    ap.add_argument('--against', metavar='PHOSPHOR', help='a second phosphor binary')
    ap.add_argument('--python', action='store_true', help='CPython beside it')
    a = ap.parse_args()
    if a.runs < 1:
        ap.error('--runs must be at least 1')

    exe = os.path.join(ROOT, 'bin', 'phosphor' + ('.exe' if os.name == 'nt' else ''))
    columns = [('phosphor', lambda name: [exe, os.path.join(DIR, name + '.bas')])]
    if a.against:
        columns.append(('against', lambda name: [os.path.abspath(a.against),
                                                 os.path.join(DIR, name + '.bas')]))
    if a.python:
        columns.append(('python', lambda name: [sys.executable, '-c', PYTHON[name]]))

    ok = True
    idle = {}
    with tempfile.TemporaryDirectory() as tmp:
        empty = os.path.join(tmp, 'empty.bas')
        with open(empty, 'w') as f:
            f.write('rem\n')
        for title, cmd in columns:
            c = [sys.executable, '-c', ''] if title == 'python' else [cmd('loop')[0], empty]
            idle[title] = best(c, '', a.runs)
            ok = ok and idle[title] is not None
    if not ok:
        return 1

    print('%-10s' % 'ms' + ''.join('%12s' % t for t, _ in columns))
    for name, want in programs():
        row = '%-10s' % name
        for title, cmd in columns:
            t = best(cmd(name), want, a.runs)
            if t is None:
                ok = False
                row += '%12s' % '-'
            else:
                row += '%12.0f' % (t - idle[title])
        print(row)
    print('%-10s' % 'start-up' + ''.join('%12.0f' % idle[t] for t, _ in columns))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
