#!/usr/bin/env python3
"""One debug-protocol session, driven the way PhosphorIDE will drive it.

THE EDITOR LISTENS AND THE DEBUGGEE CONNECTS -- that is the spec's direction, and
getting it backwards is the first thing a host implementer gets wrong. This script
stands in for the editor: it binds 127.0.0.1 on an ephemeral port, launches
`phosphor debug --port N`, and drives one whole session.

It is Python because the suite already requires Python for nine gates, and because
the other end of this protocol is a separate program in a separate repository: a
test written in the host's own language could agree with the host about something
the spec does not say.

Usage: debug_protocol_test.py <phosphor.exe> <file.bas>
"""
import json
import socket
import threading
import time
import subprocess
import io
import os
import sys
import tempfile

EXE = os.path.abspath(sys.argv[1])

# THE FIXTURE IS WRITTEN HERE, not carried as a file in a corpus: the assertions
# below name its line numbers, and a program that lives beside them cannot drift
# from them. Line 11 is inside the three-pass loop on purpose -- a breakpoint in a
# loop must fire once per pass, and the first version of this script asserted once.
PROGRAM = [
    'rem a small program with a function, for the debug protocol test',
    'total = 0',
    '',
    'function dobro(n) local r',
    '  r = n * 2',
    '  return r',
    'endfunction',
    '',
    'for i = 1 to 3',
    '  parcela = dobro(i)',
    '  total = total + parcela',
    '  println "i="; i; " parcela="; parcela',
    'next',
    '',
    'println "total="; total',
    'end',
]
WORK = tempfile.mkdtemp(prefix='phosphor-dbgproto-')
BAS = os.path.join(WORK, 'q.bas')
io.open(BAS, 'w', encoding='ascii', newline=chr(10)).write(
    chr(10).join(PROGRAM) + chr(10))

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', 0))
srv.listen(1)
port = srv.getsockname()[1]
print('editor listening on 127.0.0.1:%d' % port)

proc = subprocess.Popen([EXE, 'debug', '--port', str(port), BAS],
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                        stdin=subprocess.DEVNULL)

srv.settimeout(10)
conn, _ = srv.accept()
conn.settimeout(15)
print('host connected')

buf = b''
seq = 0
events = []


def send(**kw):
    global seq
    seq += 1
    kw['seq'] = seq
    line = json.dumps(kw) + '\n'
    conn.sendall(line.encode('utf-8'))
    return seq


def frames(until_seq=None, until_event=None, limit=40):
    """Read frames until the response to until_seq, or one of until_event, arrives.

    until_event takes a name or a tuple. It must, because after `continue` the
    next thing the host says is either `stopped` (it hit the line again) or
    `exited` (it finished) -- and a reader that only returns on one of those sits
    blocked while the host sits waiting for a command. That deadlock was this
    script's, not the host's.
    """
    want = ()
    if isinstance(until_event, str):
        want = (until_event,)
    elif until_event:
        want = tuple(until_event)
    global buf
    got = []
    for _ in range(limit):
        while b'\n' not in buf:
            chunk = conn.recv(4096)
            if not chunk:
                return got
            buf += chunk
        line, buf = buf.split(b'\n', 1)
        if not line.strip():
            continue
        o = json.loads(line.decode('utf-8'))
        got.append(o)
        if 'event' in o:
            events.append(o)
            if o['event'] in want:
                return got
        elif until_seq and o.get('seq') == until_seq:
            return got
    return got


ok = []
bad = []


def check(name, cond, detail=''):
    (ok if cond else bad).append(name)
    print('  %-42s %s %s' % (name, 'PASS' if cond else 'FAIL', detail if not cond else ''))


# 1. initialize
s1 = send(cmd='initialize', protocol=1, client='editor.py')
r = [f for f in frames(until_seq=s1) if f.get('seq') == s1][0]
check('initialize answers ok', r.get('ok') is True, str(r))
check('protocol is 1', r.get('protocol') == 1, str(r.get('protocol')))
caps = r.get('capabilities', {})
check('capabilities present', isinstance(caps, dict) and len(caps) == 6, str(caps))
check('evaluate is offered', caps.get('evaluate') is True, str(caps))
check('and evaluateCalls says what it will not do',
      caps.get('evaluateCalls') is False, str(caps))
check('conditional breakpoints are offered',
      caps.get('conditionalBreakpoints') is True, str(caps))
check('setVariable is not -- the capability is reserved, there is no command',
      caps.get('setVariable') is False, str(caps))
check('stepOut and pause offered', caps.get('stepOut') and caps.get('pause'), str(caps))

# 2. setBreakpoints before launch
s2 = send(cmd='setBreakpoints', path=BAS, lines=[11])
r = [f for f in frames(until_seq=s2) if f.get('seq') == s2][0]
check('setBreakpoints answers the set', r.get('ok') is True and r.get('lines') == [11], str(r))

# 2a. THE REPLY IS WHAT WAS INSTALLED, NOT WHAT WAS ASKED FOR. The spec is explicit
#     (docs/debug-protocol.md in PhosphorIDE): a line holding no executable
#     statement has nowhere to stop, and the editor draws the difference so a
#     breakpoint that will never fire looks different from one that will. This host
#     used to echo the request straight back, so every mark looked verified.
#     Line 1 of the fixture is a `rem`, and line 3 is blank.
s2a = send(cmd='setBreakpoints', path=BAS, lines=[1, 3, 11])
r = [f for f in frames(until_seq=s2a) if f.get('seq') == s2a][0]
check('a comment and a blank line come back unverified', r.get('lines') == [11], str(r))

# 2b. AND THE SAME LINE ASKED FOR TWICE IS ANSWERED ONCE. `a = 1 : b = 2` emits two
#     statement boundaries on one line, so the engine's own set can repeat.
s2b = send(cmd='setBreakpoints', path=BAS, lines=[11, 11])
r = [f for f in frames(until_seq=s2b) if f.get('seq') == s2b][0]
check('a duplicated line is answered once', r.get('lines') == [11], str(r))

# 2c. A FRAME WITH NO `lines` KEY MUST NOT KILL THE DEBUGGEE. `lines` is optional
#     and this host reached TJSONData.Clone -- `virtual; abstract` -- through nil
#     to build its reply, so the exception escaped into the VM thread and the
#     editor saw a connection reset. One conformant frame, one dead process.
s2c = send(cmd='setBreakpoints', path=BAS)
r = [f for f in frames(until_seq=s2c) if f.get('seq') == s2c]
check('a frame with no lines key is answered, not fatal', len(r) == 1, 'no reply: the debuggee died')
if r:
    check('an absent set is the empty set', r[0].get('lines') == [], str(r[0]))

# put the real breakpoint back for the rest of the session -- and with it line 4,
# the `function dobro` header. 2d. WHAT IS ARMED IS WHAT THE REPLY SAYS: the reply
#     left the header out (StoppableLines has no header) while the set that was
#     ARMED kept it, so the program stopped on line 4 -- which runs first, the
#     definition's own boundary -- under a reply that said it was not installed
#     (2026-10-07). The first stop below must be 11.
s2d = send(cmd='setBreakpoints', path=BAS, lines=[4, 11])
r = [f for f in frames(until_seq=s2d) if f.get('seq') == s2d][0]
check('a function header is answered as not installed', r.get('lines') == [11], str(r))

# 3. a command in the wrong state is refused, never ignored
s3 = send(cmd='stackTrace')
r = [f for f in frames(until_seq=s3) if f.get('seq') == s3][0]
check('stackTrace refused while not stopped', r.get('ok') is False and 'error' in r, str(r))

# 4. launch, then the stop
s4 = send(cmd='launch', program=BAS, stopAtEntry=False)
r = [f for f in frames(until_seq=s4) if f.get('seq') == s4][0]
check('launch acknowledged', r.get('ok') is True, str(r))

got = frames(until_event='stopped')
ev = [f for f in got if f.get('event') == 'stopped']
check('stopped event arrived', len(ev) == 1, str(got))
if ev:
    check('stopped at the armed line', ev[0].get('line') == 11, str(ev[0]))
    check('reason is breakpoint', ev[0].get('reason') == 'breakpoint', str(ev[0]))

# 5. stackTrace while stopped
s5 = send(cmd='stackTrace')
r = [f for f in frames(until_seq=s5) if f.get('seq') == s5][0]
fr = r.get('frames', [])
check('stackTrace answers frames', r.get('ok') is True and len(fr) >= 1, str(r))
if fr:
    check('frame 0 is innermost and has the line', fr[0].get('index') == 0 and fr[0].get('line') == 11, str(fr[0]))
    check('outermost frame is (main)', fr[-1].get('name') == '(main)', str(fr[-1]))

# 6. variables while stopped
s6 = send(cmd='variables', frame=0)
r = [f for f in frames(until_seq=s6) if f.get('seq') == s6][0]
vs = r.get('variables', [])
names = {v['name']: v for v in vs}
check('variables answers a list', r.get('ok') is True and len(vs) > 0, str(r)[:200])
check('a global is named with its value', 'total' in names, sorted(names))
if 'total' in names:
    check('kind is one of the five', names['total'].get('kind') in
          ('number', 'int', 'string', 'bool', 'handle'), str(names['total']))
    check('scope is said', names['total'].get('scope') in ('local', 'global'), str(names['total']))

# 6b. A MALFORMED ELEMENT INSIDE `lines` MUST NOT KILL THE DEBUGGEE. fpjson's
#     Integers[] converts, so a string, a JSON null and a nested array each raise
#     from inside the parse loop. An editor is a program and programs have bugs;
#     the host must not die of someone else's. A bad element is dropped, and the
#     editor learns which by what comes back -- the same mechanism that reports a
#     line no statement starts on. 11 is the loop line and stays armed.
s6b = send(cmd='setBreakpoints', path=BAS, lines=[11, 'eleven', None, [11], -1, 0])
r = [f for f in frames(until_seq=s6b) if f.get('seq') == s6b]
check('a malformed element is dropped, not fatal', len(r) == 1, 'no reply: the debuggee died')
if r:
    check('only the usable line survives', r[0].get('lines') == [11], str(r[0]))

# 6b2. A FLOAT IS NOT A LINE NUMBER. JSON has one number type, and fpjson's AsInt64
#      ROUNDS a float: 1.5 armed line 2, and 1e300 raised EInvalidOp from inside the
#      parse loop and killed the debuggee (2026-10-07). 11.0 is a float too -- a
#      line number has no fraction to write -- so all three are dropped, like any
#      element that is not an integer.
s6b2 = send(cmd='setBreakpoints', path=BAS, lines=[11, 1.5, 1e300, 11.0])
r = [f for f in frames(until_seq=s6b2) if f.get('seq') == s6b2]
check('a float element is dropped, not fatal', len(r) == 1, 'no reply: the debuggee died')
if r:
    check('and it arms nothing', r[0].get('lines') == [11], str(r[0]))

# 6c. AND THE SET CAN BE REPLACED WHILE STOPPED, which is the state an editor is
#     always in when a person moves a breakpoint. TPhosphorEngine.ArmDebug used to
#     forward to FVM and FReplVM only -- both nil during Run -- while the live VM
#     is FLiveVM, the very object DebugVM hands the host. So this was acknowledged
#     with the right lines, armed nothing, and the program ran to the end.
#     Re-armed to 11 alone below, so the three-pass count further down still holds.
s6c = send(cmd='setBreakpoints', path=BAS, lines=[11])
r = [f for f in frames(until_seq=s6c) if f.get('seq') == s6c][0]
check('the set can be replaced while stopped', r.get('lines') == [11], str(r))

# 7. EVALUATE, at a TOP-LEVEL stop. The frame case needs an activation and gets
#    its own session at the end of this file; what belongs here is the half that
#    is about the globals of a program standing still, and the half that is about
#    what an `expr` string may not be allowed to do.
#
#    THE REFUSALS ARE THE POINT OF THIS BLOCK. `expr` is a string an editor sends
#    verbatim, so it is the one field of this protocol an attacker-shaped input
#    reaches directly, and the host's answer must come from the INSTRUCTIONS the
#    expression compiled to rather than from any rule about its text. Each line
#    below was a string that compiled cleanly.


def ev(expr, frame=0):
    sN = send(cmd='evaluate', frame=frame, expr=expr)
    a = [f for f in frames(until_seq=sN) if f.get('seq') == sN][0]
    if a.get('ok'):
        return '%s:%s' % (a.get('kind'), a.get('result'))
    return 'error:%s' % a.get('error')


# The program is stopped inside the loop at line 11, so `i` has a value and
# `total` has the sum so far. Derived from the source, not from a run: the first
# pass reaches line 11 with i=1 and parcela=dobro(1)=2, and total is still 0
# because line 11 is the statement that adds it.
check('a global', ev('parcela') == 'int:2', ev('parcela'))
check('arithmetic over two globals', ev('total + parcela') == 'int:2',
      ev('total + parcela'))
check('a comparison is a bool', ev('i = 1') == 'bool:true', ev('i = 1'))
# THE LANGUAGE'S OWN IRREGULARITIES, which is what reusing the compiler buys and
# what any second parser would get wrong: `^` is left-associative over a PRIMARY
# base, so unary minus binds looser than it does.
check('-2 ^ 2 is -4, not 4', ev('-2 ^ 2') == 'number:-4', ev('-2 ^ 2'))
check('2 ^ 3 ^ 2 is 64, not 512', ev('2 ^ 3 ^ 2') == 'number:64', ev('2 ^ 3 ^ 2'))
check('an expression that faults says why',
      ev('total / 0') == 'error:division by zero', ev('total / 0'))
check('a name the program has not got is refused, not answered as 0',
      ev('naosei') == 'error:no variable "naosei" here', ev('naosei'))

# EVERY ONE OF THESE COMPILES. The compiler's own refusals are incidental -- they
# land on a trailing fragment failing to be a statement, not on the payload -- so
# balancing the tail gets all of them past it, and only the instruction walk is
# left standing. A comment defeats any scheme that neutralises the tail by
# appending a terminator, because a comment eats the terminator.
for bad_expr, why in [
        ('total) : total = 99 : println (1', 'a second statement'),
        ('total)\ntotal = 99\n__x = (1', 'a newline'),
        ('total) : total = 99 rem ', 'a comment after the payload'),
        ("total) : total = 99 'x", 'the apostrophe comment form'),
        ('total) : println "pwned" : println (1', 'output'),
        ('total) : open "x" for output as #1 : println (1', 'a file'),
        ('total) : end : println (1', 'halting the debuggee'),
        ('total) : input a$ : println (1', 'blocking on stdin'),
        ('total) : total += 1 : println (1', 'a compound assignment'),
        ('total) : swap total, i : println (1', 'a swap'),
        ('dobro(1)', 'a user function'),
        ('len("ab")', 'a library call'),
]:
    check('refused: ' + why, ev(bad_expr).startswith('error:'), ev(bad_expr))

# AND THE PROGRAM DID NOT MOVE. Every global, after all of that.
sV = send(cmd='variables', frame=0)
rV = [f for f in frames(until_seq=sV) if f.get('seq') == sV][0]
gs = {v['name']: v['value'] for v in rV.get('variables', [])}
check('the globals are exactly where they were',
      gs.get('total') == '0' and gs.get('i') == '1' and gs.get('parcela') == '2',
      str(gs))

s7 = send(cmd='evaluate', frame=9)
r = [f for f in frames(until_seq=s7) if f.get('seq') == s7][0]
check('a missing expr is refused, not treated as empty', r.get('ok') is False, str(r))

# 8. continue to the end
s8 = send(cmd='continue')
r = [f for f in frames(until_seq=s8) if f.get('seq') == s8][0]
check('continue acknowledged', r.get('ok') is True, str(r))

# The armed line is inside a three-pass loop, so it stops once per pass: answer
# each one. The first version of this sent one `continue` and waited for `exited`,
# which is the editor's mistake and not the host's.
ex = []
for _ in range(6):
    got = frames(until_event=('exited', 'stopped'), limit=20)
    ex = [f for f in got if f.get('event') == 'exited']
    if ex:
        break
    if [f for f in got if f.get('event') == 'stopped']:
        sN = send(cmd='continue')
        frames(until_seq=sN)
stops = [f for f in events if f.get('event') == 'stopped']
check('exited event arrived', len(ex) == 1, str(got)[:200])
if ex:
    check('exitCode is 0', ex[0].get('exitCode') == 0, str(ex[0]))
check('the loop line stopped once per pass', len(stops) == 3, '%d stops' % len(stops))

out, err = proc.communicate(timeout=15)
check('process exited 0', proc.returncode == 0, 'rc=%s err=%s' % (proc.returncode, err[:200]))
check("the program's own stdout is untouched",
      out.replace(b'\r\n', b'\n') == b'i=1 parcela=2\ni=2 parcela=4\ni=3 parcela=6\ntotal=12\n',
      repr(out))

conn.close()
srv.close()

# ---------------------------------------------------------------------------
# SECOND SESSION: PAUSE A PROGRAM THAT NEVER STOPS ON ITS OWN.
#
# It needs its own session and its own fixture because no other case in this file
# has the shape: no breakpoint anywhere, and long enough to still be running when
# the editor asks. `pause` was advertised `true` in the handshake from the day the
# protocol shipped and could not fire -- while the program ran, NOTHING READ THE
# SOCKET, so the frame sat in the inbox and the next thing the editor saw was
# `exited`. A capability that lies is worse than one that is absent.
#
# This is thread timing, so it is the case that has to pass on Linux too.
#
# THE PROGRAM CANNOT FINISH UNTIL THIS SCRIPT RELEASES IT, and that is the repair
# of 2026-10-05. It used to be a 6 000 000-iteration loop, about 7 s under the
# debug host, on the assumption that it would still be running when `pause` went
# out a second after `launch`. On the Linux VM it was not, in about 1 run in 8:
# the one-second `recv` that asserts "nothing arrives unasked" did not wake for
# 7.2 s -- measured on the monotonic clock, one `recv` call, then the `exited`
# frame -- because that VM's timers oversleep badly while a phosphor process
# keeps a CPU busy (0.3-0.5 s on a 0.1 s sleep, 0.02 s with nothing running).
# By the time the test asked to pause, there was no program left. The host had
# done nothing wrong. A sentinel file holds the program in its loop instead, so a
# late wake-up can delay this test but cannot change what it measures.
# ---------------------------------------------------------------------------
BAS2 = os.path.join(WORK, 'loop.bas')
GO2 = os.path.join(WORK, 'loop.go')
with open(BAS2, 'w', newline='\n') as f:
    f.write('t = 0\n'
            'while file_exists("%s") = 0\n'
            '  t = t + 1\n'
            'wend\n'
            's = 0\n'
            'for k = 1 to 1000\n'
            '  s = s + k\n'
            'next\n'
            'println "s="; s\n'
            'end\n' % GO2.replace(chr(92), '/'))

srv2 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv2.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv2.bind(('127.0.0.1', 0))
srv2.listen(1)
port2 = srv2.getsockname()[1]
proc2 = subprocess.Popen([EXE, 'debug', '--port', str(port2), BAS2],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv2.settimeout(10)
conn2, _ = srv2.accept()
conn2.settimeout(30)

seq2 = [0]
buf2 = [b'']


def send2(**kw):
    seq2[0] += 1
    kw['seq'] = seq2[0]
    conn2.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    return seq2[0]


def recv2(timeout=30):
    conn2.settimeout(timeout)
    while b'\n' not in buf2[0]:
        try:
            chunk = conn2.recv(65536)
        except socket.timeout:
            return None
        if not chunk:
            return None
        buf2[0] += chunk
    line, buf2[0] = buf2[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


def until2(pred, timeout=30, tries=60):
    for _ in range(tries):
        m = recv2(timeout)
        if m is None:
            return None
        if pred(m):
            return m
    return None


s = send2(cmd='initialize')
until2(lambda m: m.get('seq') == s)
s = send2(cmd='setBreakpoints', path=BAS2, lines=[])
until2(lambda m: m.get('seq') == s)
s = send2(cmd='launch', stopAtEntry=False)
until2(lambda m: m.get('seq') == s)

# The host arms stop-at-entry ALWAYS, because a stop is the only thread-safe
# moment to take the running VM. The editor said it did not want to stop there,
# so that entry stop must be invisible: nothing may arrive unasked.
check('a silent entry resume sends nothing', recv2(timeout=1.0) is None)

s = send2(cmd='pause')
r = until2(lambda m: m.get('seq') == s, timeout=15)
check('pause is answered while the program runs', r is not None and r.get('ok') is True, str(r))

ev = until2(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('pause actually stops the program',
      ev is not None and ev.get('event') == 'stopped', str(ev))
if ev and ev.get('event') == 'stopped':
    check('the stop says it was a pause', ev.get('reason') == 'pause', str(ev))
    s = send2(cmd='variables', frame=0)
    r = until2(lambda m: m.get('seq') == s, timeout=15)
    got = {v['name']: v for v in (r.get('variables') or [])} if r else {}
    check('the paused frame reads its variables mid-flight', 't' in got, sorted(got))
    s = send2(cmd='continue')
    until2(lambda m: m.get('seq') == s, timeout=15)

# Released only now, after the pause has been asked, answered and resumed -- so
# nothing about how fast either process runs can let it finish early.
open(GO2, 'w').close()
ex2 = until2(lambda m: m.get('event') == 'exited', timeout=60)
check('the paused program runs on to exit', ex2 is not None and ex2.get('exitCode') == 0, str(ex2))
out2, _ = proc2.communicate(timeout=60)
# 1 + 2 + ... + 1000 = 1000 * 1001 / 2 = 500500, computed after the release.
check('and finished its own work after being paused',
      b's=500500' in out2.replace(b'\r\n', b'\n'), repr(out2[:60]))
conn2.close()
srv2.close()

# ---------------------------------------------------------------------------
# THIRD SESSION: A LOOP WHOSE BODY IS ONE LINE.
#
# This shape exists because it caught a regression that nothing else could see.
# When the reader thread began nudging the VM so `pause` could work, it nudged for
# EVERY frame -- including the `continue` that arrives while the program is
# already stopped and already reading its inbox. That nudge then fired at the
# first boundary after the resume, as a pause stop nobody asked for, and the drain
# resumed silently from it.
#
# Harmless when that boundary is an ordinary line. NOT harmless when it is the
# armed one -- and with a ONE-LINE BODY it always is, because the boundary after
# the body is the body again. A three-pass loop reported two stops, in both `for`
# and `while`, while every two-line body was unaffected. 39 protocol assertions
# and both byte-exact suites passed straight through it.
# ---------------------------------------------------------------------------
BAS3 = os.path.join(WORK, 'tight.bas')
with open(BAS3, 'w', newline='\n') as f:
    f.write('t = 0\nfor i = 1 to 3\n  t = t + i\nnext\nprintln "t="; t\nend\n')

srv3 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv3.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv3.bind(('127.0.0.1', 0))
srv3.listen(1)
port3 = srv3.getsockname()[1]
proc3 = subprocess.Popen([EXE, 'debug', '--port', str(port3), BAS3],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv3.settimeout(10)
conn3, _ = srv3.accept()
conn3.settimeout(30)

seq3 = [0]
buf3 = [b'']


def send3(**kw):
    seq3[0] += 1
    kw['seq'] = seq3[0]
    conn3.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    return seq3[0]


def recv3(timeout=30):
    conn3.settimeout(timeout)
    while b'\n' not in buf3[0]:
        try:
            chunk = conn3.recv(65536)
        except socket.timeout:
            return None
        if not chunk:
            return None
        buf3[0] += chunk
    line, buf3[0] = buf3[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


def until3(pred, timeout=30, tries=80):
    for _ in range(tries):
        m = recv3(timeout)
        if m is None:
            return None
        if pred(m):
            return m
    return None


s = send3(cmd='initialize')
until3(lambda m: m.get('seq') == s)
# Line 3 is the whole body. Lines 1 and 5 are statements too, so the reply must
# carry exactly what was asked for -- this case is about the COUNT, not filtering.
s = send3(cmd='setBreakpoints', path=BAS3, lines=[3])
r = until3(lambda m: m.get('seq') == s)
check('the single body line is installed', r is not None and r.get('lines') == [3], str(r))
s = send3(cmd='launch')
until3(lambda m: m.get('seq') == s)

tight = 0
gone = False
for _ in range(12):
    ev = until3(lambda m: m.get('event') in ('stopped', 'exited'), timeout=20)
    if ev is None:
        break
    if ev.get('event') == 'exited':
        gone = True
        break
    tight += 1
    s = send3(cmd='continue')
    until3(lambda m: m.get('seq') == s, timeout=20)

check('a one-line loop body stops once per pass, not once less', tight == 3,
      '%d stops' % tight)
check('and the program then exits', gone)
out3, _ = proc3.communicate(timeout=60)
check('having done all three passes of its own work',
      b't=6' in out3.replace(b'\r\n', b'\n'), repr(out3[:40]))
conn3.close()
srv3.close()

# ---------------------------------------------------------------------------
# FOURTH SESSION: THE FIRST EXECUTED STATEMENT, AND A LINE FOR EVERY FRAME.
#
# Two defects PhosphorIDE found by driving this host, both reported on
# 2026-09-16 and both invisible to the 52 assertions above.
#
# (a) A breakpoint on the first EXECUTED STATEMENT was answered installed and
#     never fired. Not line 1: this file's own main fixture opens with a `rem`,
#     so it was line 2 that could not be stopped on -- which is exactly why
#     nobody noticed. Every fixture anyone writes has a comment at the top.
#
#     The mechanism was three sites each right on its own. This host always arms
#     with stop-at-entry, because a stop is the only thread-safe moment to take
#     FRunVM; the engine's DebugPoll tests entry BEFORE breakpoints and guards
#     the second with `if (not stop)`; and OnStop then resumed silently from an
#     entry the editor had not asked for. The user's breakpoint went with it.
#
# (b) stackTrace gave a line only to the innermost frame. The fixtures below are
#     recursive on purpose: every caller is the SAME line, so an off-by-one that
#     reported the callee's line instead of the call site would still look
#     plausible -- `(main)` is what separates them, and it must carry the line of
#     the outermost call and not the function's own.
# ---------------------------------------------------------------------------
BAS4 = os.path.join(WORK, 'first.bas')
with open(BAS4, 'w', newline='\n') as f:
    # Line 1 IS the first statement here -- no comment to hide behind.
    f.write('a = 1\nb = 2\nprintln "s="; a + b\nend\n')

srv4 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv4.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv4.bind(('127.0.0.1', 0))
srv4.listen(1)
port4 = srv4.getsockname()[1]
proc4 = subprocess.Popen([EXE, 'debug', '--port', str(port4), BAS4],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv4.settimeout(10)
conn4, _ = srv4.accept()
conn4.settimeout(30)

seq4 = [0]
buf4 = [b'']


def send4(**kw):
    seq4[0] += 1
    kw['seq'] = seq4[0]
    try:
        conn4.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    except OSError:
        pass          # the peer is gone; the assertions below say so
    return seq4[0]


def recv4(timeout=30):
    conn4.settimeout(timeout)
    while b'\n' not in buf4[0]:
        try:
            chunk = conn4.recv(65536)
        except socket.timeout:
            return None
        except OSError:
            # A HOST THAT HAS GONE IS NOT A CRASH IN THE HARNESS. After `exited`
            # this host closes the socket, and Windows answers the next recv with
            # WSAECONNABORTED rather than with an orderly zero-length read -- so a
            # session that ends EARLIER than the script expects (which is exactly
            # what a broken fix looks like) killed the script instead of failing
            # its assertions. Seen on 2026-09-16 while watching these very checks
            # fail under a deliberate mutation: two FAILs printed and the
            # remaining six never ran. A harness must be able to report a failure,
            # not only to have one.
            return None
        if not chunk:
            return None
        buf4[0] += chunk
    line, buf4[0] = buf4[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


def until4(pred, timeout=30, tries=60):
    for _ in range(tries):
        m = recv4(timeout)
        if m is None:
            return None
        if pred(m):
            return m
    return None


s = send4(cmd='initialize')
until4(lambda m: m.get('seq') == s)
s = send4(cmd='setBreakpoints', path=BAS4, lines=[1])
r = until4(lambda m: m.get('seq') == s)
check('line 1 is installed when line 1 is a statement',
      r is not None and r.get('lines') == [1], str(r))
s = send4(cmd='launch', stopAtEntry=False)
until4(lambda m: m.get('seq') == s)

ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('a breakpoint on the FIRST executed statement fires',
      ev is not None and ev.get('event') == 'stopped' and ev.get('line') == 1,
      str(ev))
check('and says breakpoint, not entry',
      ev is not None and ev.get('reason') == 'breakpoint', str(ev))
s = send4(cmd='continue')
until4(lambda m: m.get('seq') == s)
ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('it fires ONCE -- the program runs to the end after it',
      ev is not None and ev.get('event') == 'exited', str(ev))
try:
    out4, _ = proc4.communicate(timeout=60)
except subprocess.TimeoutExpired:
    proc4.kill()
    out4 = b''
check('and the program did its own work',
      b's=3' in out4.replace(b'\r\n', b'\n'), repr(out4[:40]))
conn4.close()
srv4.close()

# ONE EVENT, NOT TWO, when the editor asks for BOTH an entry stop and a
# breakpoint on that same first statement. The fix for (a) turns an unasked entry
# into a breakpoint; it must not also turn an ASKED-FOR entry into a second stop.
# Re-arming mid-run produced exactly that shape once before (a three-pass loop
# reporting four stops), so it is pinned here rather than argued about.
srv5 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv5.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv5.bind(('127.0.0.1', 0))
srv5.listen(1)
port5 = srv5.getsockname()[1]
proc5 = subprocess.Popen([EXE, 'debug', '--port', str(port5), BAS4],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv5.settimeout(10)
conn5, _ = srv5.accept()
conn5.settimeout(30)
seq4[0] = 0
buf4[0] = b''
conn4 = conn5          # reuse the helpers above on the new socket
s = send4(cmd='initialize')
until4(lambda m: m.get('seq') == s)
s = send4(cmd='setBreakpoints', path=BAS4, lines=[1])
until4(lambda m: m.get('seq') == s)
s = send4(cmd='launch', stopAtEntry=True)
until4(lambda m: m.get('seq') == s)
ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('stopAtEntry plus a breakpoint on that line reports entry',
      ev is not None and ev.get('reason') == 'entry' and ev.get('line') == 1,
      str(ev))
s = send4(cmd='continue')
until4(lambda m: m.get('seq') == s)
ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('and exactly once -- no second stop on the same statement',
      ev is not None and ev.get('event') == 'exited', str(ev))
proc5.communicate(timeout=60)
conn5.close()
srv5.close()

# --- (b) a line for every frame -------------------------------------------
BAS6 = os.path.join(WORK, 'deep.bas')
with open(BAS6, 'w', newline='\n') as f:
    f.write('rem recursion, so the stack has callers to name\n'      # 1
            'function down(n) local r\n'                             # 2
            '  if n <= 0 then\n'                                     # 3
            '    println "bottom"\n'                                 # 4
            '    return 0\n'                                         # 5
            '  endif\n'                                              # 6
            '  r = down(n - 1)\n'                                    # 7
            '  return r + n\n'                                       # 8
            'endfunction\n'                                          # 9
            '\n'                                                     # 10
            'total = down(3)\n'                                      # 11
            'println "total="; total\n'                              # 12
            'end\n')                                                 # 13

srv6 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv6.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv6.bind(('127.0.0.1', 0))
srv6.listen(1)
port6 = srv6.getsockname()[1]
proc6 = subprocess.Popen([EXE, 'debug', '--port', str(port6), BAS6],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv6.settimeout(10)
conn6, _ = srv6.accept()
conn6.settimeout(30)
seq4[0] = 0
buf4[0] = b''
conn4 = conn6
s = send4(cmd='initialize')
until4(lambda m: m.get('seq') == s)
s = send4(cmd='setBreakpoints', path=BAS6, lines=[4])
until4(lambda m: m.get('seq') == s)
s = send4(cmd='launch', stopAtEntry=False)
until4(lambda m: m.get('seq') == s)
ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('stopped at the bottom of the recursion',
      ev is not None and ev.get('line') == 4, str(ev))

s = send4(cmd='stackTrace')
r = until4(lambda m: m.get('seq') == s)
fr = (r or {}).get('frames', [])
check('four calls and (main)', len(fr) == 5, '%d frames' % len(fr))
if len(fr) == 5:
    check('the innermost frame carries the stop line',
          fr[0].get('line') == 4, str(fr[0]))
    # `down` calls itself on line 7, so every caller but main is standing there.
    check('every caller carries its own call site',
          [f.get('line') for f in fr[1:4]] == [7, 7, 7],
          str([f.get('line') for f in fr]))
    # THE ASSERTION THAT SEPARATES A RIGHT ANSWER FROM A SHIFTED ONE: main called
    # down from line 11, and down's own body is nowhere near it.
    check('(main) carries the outermost call, not the callee',
          fr[4].get('name') == '(main)' and fr[4].get('line') == 11, str(fr[4]))
    check('no frame is left without a line',
          all(f.get('line', 0) > 0 for f in fr),
          str([f.get('line') for f in fr]))

# The frame index still selects the right activation -- the lines must not have
# come at the cost of what was already right.
s = send4(cmd='variables', frame=3)
r = until4(lambda m: m.get('seq') == s)
vs = {v['name']: v['value'] for v in (r or {}).get('variables', [])}
check('frame 3 is the outermost down, called with 3',
      vs.get('n') == '3', str(vs))

s = send4(cmd='continue')
until4(lambda m: m.get('seq') == s)
until4(lambda m: m.get('event') == 'exited', timeout=15)
out6, _ = proc6.communicate(timeout=60)
check('the recursion produced its own answer',
      b'total=6' in out6.replace(b'\r\n', b'\n'), repr(out6[:60]))
conn6.close()
srv6.close()

# ---------------------------------------------------------------------------
# SEVENTH SESSION: EVALUATE IN A NAMED FRAME, AND THE ONE CALL THAT IS NOT A CALL.
#
# Roadmap item 25's done-when names three cases, and only one of them needs an
# activation: a LOCAL in a named frame. It needs its own session because every
# other fixture in this file stops at the top level.
#
# Three rules are pinned here that nothing else can witness:
#
#  * A LOCAL SHADOWS A GLOBAL OF THE SAME NAME, and the answer depends on which
#    frame was asked. The expected values are derived from the source -- passo(21)
#    sets its own `soma` to 42 while the global stays 1000 -- and never from a run.
#
#  * `a@[i]` REACHES A CALL, because the compiler lowers bracket sugar to
#    `arr_get` (PhosphorCompiler.pas:1035). Every other registered name is
#    refused, so this is the one place a call is allowed and it has to be shown
#    working, or the allowance is untested code.
#
#  * AND THE ALLOWANCE IS SHADOWABLE. opCall asks the program's own functions
#    before the registry, so a program defining `function arr_get(...)` would turn
#    `a@[1]` in a watch box into arbitrary user code. Removing that one guard was
#    measured turning four of these assertions red, which is the only evidence
#    that they can fail at all.
# ---------------------------------------------------------------------------
BAS7 = os.path.join(WORK, 'eval.bas')
with open(BAS7, 'w', newline='\n') as f:
    f.write('rem evaluate, in a frame\n'          # 1
            'const lim = 10\n'                    # 2
            'soma = 1000\n'                       # 3
            'fora$ = "outside"\n'                 # 4
            'lista@ = dim@(3)\n'                  # 5
            'lista@[1] = 10\n'                    # 6
            'lista@[2] = 20\n'                    # 7
            'lista@[3] = 30\n'                    # 8
            'marca = 0 : type ponto : x, y : endtype : p@ = ponto@(7, 8)\n'   # 9
            'function arr_get(a@, k)\n'           # 10  shadows the lowering
            '  marca = 999\n'                     # 11
            '  arr_get = -1\n'                    # 12
            'endfunction\n'                       # 13
            'function passo(n) local soma, etapa$\n'   # 14
            '  soma = n * 2\n'                    # 15
            '  etapa$ = "step"\n'                 # 16
            '  parada = 1\n'                      # 17  <- the stop
            '  return soma\n'                     # 18
            'endfunction\n'                       # 19
            'on error goto aqui\n'                # 20
            'resultado = passo(21)\n'             # 21
            'println "resultado="; resultado\n'   # 22
            'println "err="; err(); "/"; errmsg$()\n'   # 23
            'end\n'                               # 24
            'aqui:\n'                             # 25
            'println "THE HANDLER RAN"\n'         # 26
            'resume next\n')                      # 27

srv7 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv7.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv7.bind(('127.0.0.1', 0))
srv7.listen(1)
port7 = srv7.getsockname()[1]
proc7 = subprocess.Popen([EXE, 'debug', '--port', str(port7), BAS7],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv7.settimeout(10)
conn7, _ = srv7.accept()
conn7.settimeout(30)
seq7 = [0]
buf7 = [b'']


def send7(**kw):
    seq7[0] += 1
    kw['seq'] = seq7[0]
    try:
        conn7.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    except OSError:
        pass
    return seq7[0]


def until7(pred, timeout=30, tries=60):
    conn7.settimeout(timeout)
    for _ in range(tries):
        while b'\n' not in buf7[0]:
            try:
                chunk = conn7.recv(65536)
            except (socket.timeout, OSError):
                return None
            if not chunk:
                return None
            buf7[0] += chunk
        line, buf7[0] = buf7[0].split(b'\n', 1)
        if not line.strip():
            continue
        m = json.loads(line.decode('utf-8'))
        if pred(m):
            return m
    return None


def ev7(expr, frame=0):
    sN = send7(cmd='evaluate', frame=frame, expr=expr)
    a = until7(lambda m: m.get('seq') == sN)
    if a is None:
        return 'error:no answer'
    if a.get('ok'):
        return '%s:%s' % (a.get('kind'), a.get('result'))
    return 'error:%s' % a.get('error')


s = send7(cmd='initialize')
until7(lambda m: m.get('seq') == s)
s = send7(cmd='setBreakpoints', path=BAS7, lines=[17])   # inside passo
until7(lambda m: m.get('seq') == s)
send7(cmd='launch')
st = until7(lambda m: m.get('event') == 'stopped')
check('stopped inside the function', (st or {}).get('line') == 17, str(st))

check('a LOCAL in a named frame', ev7('etapa$') == 'string:step', ev7('etapa$'))
check('a local shadows a global of the same name',
      ev7('soma') == 'int:42', ev7('soma'))
check('and the same name at (main) is the global',
      ev7('soma', frame=1) == 'int:1000', ev7('soma', frame=1))
check('the parameter', ev7('n') == 'int:21', ev7('n'))
check('a GLOBAL from inside the frame',
      ev7('fora$ + etapa$') == 'string:outsidestep', ev7('fora$ + etapa$'))
# A const reaches NO table at runtime -- the compiler folds it at the use site --
# so an evaluator resolving names against the program's tables would have to
# answer "no such variable". Compiling the whole source gets it right for free.
check('a const, which reaches no table at runtime',
      ev7('lim * 2') == 'int:20', ev7('lim * 2'))
check('a local named from (main) is not there',
      ev7('etapa$', frame=1) == 'error:no variable "etapa$" here',
      ev7('etapa$', frame=1))
check('a frame that is not there is refused',
      ev7('soma', frame=99).startswith('error:'), ev7('soma', frame=99))

# READING A FIELD CHANGES NOTHING, so it computes like the rest.
check('a field of a record', ev7('p@.y') == 'int:8', ev7('p@.y'))
check('a field in a condition', ev7('p@.x > 3 and p@.x < 8') == 'bool:true', ev7('p@.x > 3 and p@.x < 8'))
check('a field no type has says so', "no type declares a field 'z'" in ev7('p@.z'), ev7('p@.z'))

# THE SHADOW. This program defines arr_get, so the lowering is refused here.
check('a@[i] is refused where a user function shadows arr_get',
      ev7('lista@[2]', frame=1).startswith('error:'), ev7('lista@[2]', frame=1))
check('  and the refusal names it',
      'arr_get' in ev7('lista@[2]', frame=1), ev7('lista@[2]', frame=1))
check('s$[[n]] still works -- strchar$ is not shadowed here',
      ev7('fora$[[1]]') == 'string:o', ev7('fora$[[1]]'))

s = send7(cmd='variables', frame=0)
r = until7(lambda m: m.get('seq') == s)
vs = {(v['name'], v['scope']): v['value'] for v in (r or {}).get('variables', [])}
check('the frame and the globals are untouched by all of that',
      vs.get(('soma', 'local')) == '42' and vs.get(('soma', 'global')) == '1000'
      and vs.get(('marca', 'global')) == '0', str(vs))

# AN `ON ERROR` HANDLER IS INSTALLED AND IT MUST NOT HAVE FIRED. This is the
# shape the whole thing turns on. Evaluating `soma / 0` above raised a real
# division-by-zero, and a design that ran it in the debuggee's own VM would have
# dispatched it to the program's handler -- running the program's own code from
# inside a watch box, and leaving err()/errmsg$() answering the DEBUGGER's fault
# to the resumed script. A fault in a VM the host created and freed reaches
# neither: the handler pc, the handler flag and the three error fields all belong
# to the VM object that was thrown away.
#
# It is also the exact shape that hid a defect. TPhosphorVM.Create left
# FErrHandler at 0 -- a valid pc -- so a fresh VM carried a phantom handler, and a
# fault in an evaluation jumped to instruction 0 and re-ran the program from the
# top. See probe_bytecode's CheckFreshVMHasNoHandler.
sX = send7(cmd='evaluate', frame=0, expr='soma / 0')
rX = until7(lambda m: m.get('seq') == sX)
check('a faulting evaluation is reported, not handled',
      (rX or {}).get('ok') is False
      and 'division by zero' in ((rX or {}).get('error') or ''), str(rX))

s = send7(cmd='continue')
until7(lambda m: m.get('seq') == s)
until7(lambda m: m.get('event') == 'exited', timeout=15)
out7, _ = proc7.communicate(timeout=60)
clean7 = out7.replace(b'\r\n', b'\n')
check('the program ran on to its own answer',
      b'resultado=42' in clean7, repr(clean7[:80]))
check("the program's own ON ERROR handler never ran",
      b'THE HANDLER RAN' not in clean7, repr(clean7[:120]))
check('and err()/errmsg$() answer nothing at all afterwards',
      b'err=0/\n' in clean7 or b'err=0/' in clean7, repr(clean7[:120]))
conn7.close()
srv7.close()

# ---------------------------------------------------------------------------
# EIGHTH SESSION: A BREAKPOINT WITH A CONDITION.
#
# The fixture is a loop with a mark on its body, because a condition only means
# anything on a line that is hit more than once.
#
# FOUR RULES ARE PINNED HERE AND EACH ONE IS A DECISION THAT COULD HAVE GONE THE
# OTHER WAY:
#
#  * A condition that is FALSE is not a stop, and the editor is told nothing --
#    no event, no round trip. That is the whole point of doing this in the host.
#
#  * A condition that DOES NOT COMPILE is refused in the setBreakpoints REPLY,
#    with the line it was typed on, and the breakpoint is installed UNCONDITIONAL.
#    Refusing at reply time is what lets an editor put the message beside the line
#    while the person is still looking at it; installing it unconditional is the
#    lesser of two evils, because a mark that is visible and never honoured is
#    worse than one that fires too often.
#
#  * A condition that compiles and then CANNOT BE EVALUATED -- a name that is not
#    in scope at that line -- STOPS, and says why in the stop event's `text`. It
#    cannot be caught at reply time because scope is a frame and there is no frame
#    yet. Stopping puts the mistake in front of the person who made it; the
#    alternative is a breakpoint that silently never fires.
#
#  * A condition that is not a BOOLEAN is the same case. `if` in this language
#    refuses a non-boolean outright, so `i% + 1` as a condition is not a
#    truthiness question a debugger gets to answer differently from the language.
# ---------------------------------------------------------------------------
BAS8 = os.path.join(WORK, 'cond.bas')
with open(BAS8, 'w', newline='\n') as f:
    f.write('rem a loop with a conditional breakpoint\n'   # 1
            'total = 0\n'                                  # 2
            'for i = 1 to 20\n'                            # 3
            '  total = total + i\n'                        # 4  <- the mark
            'next\n'                                       # 5
            'println "total="; total\n')                    # 6
COND_LINE = 4


def cond_session(condition, label):
    """One whole session with one conditional breakpoint. Answers
    (reply, [stop events], stdout)."""
    srv8 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv8.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv8.bind(('127.0.0.1', 0))
    srv8.listen(1)
    p8 = srv8.getsockname()[1]
    pr = subprocess.Popen([EXE, 'debug', '--port', str(p8), BAS8],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    srv8.settimeout(15)
    c8, _ = srv8.accept()
    c8.settimeout(30)
    buf8 = [b'']
    sq = [0]

    def snd(**kw):
        sq[0] += 1
        kw['seq'] = sq[0]
        try:
            c8.sendall((json.dumps(kw) + '\n').encode('utf-8'))
        except OSError:
            pass
        return sq[0]

    def frm(until_seq=None, until_event=None, limit=120):
        out = []
        for _ in range(limit):
            while b'\n' not in buf8[0]:
                try:
                    chunk = c8.recv(65536)
                except (socket.timeout, OSError):
                    return out
                if not chunk:
                    return out
                buf8[0] += chunk
            line, buf8[0] = buf8[0].split(b'\n', 1)
            if not line.strip():
                continue
            m = json.loads(line.decode('utf-8'))
            out.append(m)
            if until_seq is not None and m.get('seq') == until_seq:
                return out
            if until_event is not None and m.get('event') == until_event:
                return out
        return out

    s = snd(cmd='initialize')
    frm(until_seq=s)
    payload = dict(cmd='setBreakpoints', path=BAS8, lines=[COND_LINE])
    if condition is not None:
        payload['conditions'] = [condition]
    s = snd(**payload)
    reply = {}
    for m in frm(until_seq=s):
        if m.get('seq') == s:
            reply = m
    snd(cmd='launch')
    stops = []
    for _ in range(40):
        got = frm(until_event='stopped', limit=40)
        st = [m for m in got if m.get('event') == 'stopped']
        if [m for m in got if m.get('event') == 'exited'] or not st:
            break
        stops.append(st[0])
        sc = snd(cmd='continue')
        frm(until_seq=sc)
    out8 = pr.communicate(timeout=30)[0].replace(b'\r\n', b'\n')
    c8.close()
    srv8.close()
    return reply, stops, out8


r8, st8, o8 = cond_session(None, 'no condition')
check('a mark with no condition stops on every pass', len(st8) == 20, str(len(st8)))
check('  and the reply has nothing to reject', 'rejected' not in r8, str(r8))

r8, st8, o8 = cond_session('i = 7', 'true once')
check('a condition true once stops once', len(st8) == 1, str(len(st8)))
check('  on the pass it names', st8 and st8[0].get('line') == COND_LINE, str(st8[:1]))
check('  and the program still finishes its own work',
      b'total=210' in o8, repr(o8[:40]))

r8, st8, o8 = cond_session('i > 99', 'never true')
check('a condition never true never stops', len(st8) == 0, str(len(st8)))
check('  and the program runs to the end anyway', b'total=210' in o8, repr(o8[:40]))

r8, st8, o8 = cond_session('i >', 'does not compile')
rj = r8.get('rejected') or []
check('a condition that does not compile is refused in the REPLY',
      len(rj) == 1, str(r8))
check('  naming the line it was typed on',
      rj and rj[0].get('line') == COND_LINE, str(rj))
check('  and quoting the condition back', rj and rj[0].get('condition') == 'i >', str(rj))
check('  with the host\'s own wording',
      rj and 'unexpected token' in (rj[0].get('error') or ''), str(rj))
check('  and the breakpoint is installed UNCONDITIONAL, not dropped',
      r8.get('lines') == [COND_LINE] and len(st8) == 20, '%s %d' % (r8.get('lines'), len(st8)))

r8, st8, o8 = cond_session('len("ab") > 1', 'calls a function')
rj = r8.get('rejected') or []
check('a condition that calls a function is refused too', len(rj) == 1, str(r8))
check('  and the refusal names the function', rj and '"len"' in (rj[0].get('error') or ''), str(rj))

r8, st8, o8 = cond_session('nosuch% = 1', 'a name nobody has')
check('a name out of scope CANNOT be caught at reply time',
      'rejected' not in r8, str(r8))
check('  so it stops instead of firing silently', len(st8) == 20, str(len(st8)))
check('  and the stop says why',
      st8 and 'nosuch%' in (st8[0].get('text') or ''), str(st8[:1]))

r8, st8, o8 = cond_session('i + 1', 'not a boolean')
check('a condition that is not a boolean stops', len(st8) == 20, str(len(st8)))
check('  and says that is what it is',
      st8 and 'not a true or false' in (st8[0].get('text') or ''), str(st8[:1]))

# ---------------------------------------------------------------------------
# A FRAME ARRIVING MID-RUN, WITH A BREAKPOINT ACTUALLY ARMED.
#
# The second session above sends `setBreakpoints ... lines=[]` at the only moment
# a frame reaches a RUNNING program, and the third arms a line but sends nothing
# while it runs. So the one construction that matters -- a frame landing on a
# boundary the editor had marked -- was covered by neither, and a defect that
# lost roughly a quarter of all breakpoint hits under ordinary editor traffic sat
# under a green suite.
#
# DebugPoll decided the reason by source order rather than by specificity: the
# interrupt a frame sets was tested before the armed line and before a pending
# step, and each later test carried `if (not stop)`. So a frame arriving on an
# armed boundary reported `pause`, the host's drain saw nothing that asked to
# stop, and resumed -- and because the flag is consumed in the same operation,
# the hit was gone rather than deferred.
#
# Measured on the build before the repair: 762, 751 and 753 stops out of 1000
# with one unrelated frame every half millisecond. The program finished all 1000
# iterations every time; only the stops vanished.
# ---------------------------------------------------------------------------
BAS4 = os.path.join(WORK, 'traffic.bas')
with open(BAS4, 'w', newline='\n') as f:
    f.write('t = 0\nfor i = 1 to 40\n  t = t + i\n  u = t\nnext\nprintln "t="; t\nend\n')

srv4 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv4.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv4.bind(('127.0.0.1', 0))
srv4.listen(1)
port4 = srv4.getsockname()[1]
proc4 = subprocess.Popen([EXE, 'debug', '--port', str(port4), BAS4],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv4.settimeout(10)
conn4, _ = srv4.accept()
conn4.settimeout(30)

seq4 = [0]
buf4 = [b'']


def send4(**kw):
    seq4[0] += 1
    kw['seq'] = seq4[0]
    conn4.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    return seq4[0]


def recv4(timeout=30):
    conn4.settimeout(timeout)
    while b'\n' not in buf4[0]:
        try:
            chunk = conn4.recv(65536)
        except socket.timeout:
            return None
        if not chunk:
            return None
        buf4[0] += chunk
    line, buf4[0] = buf4[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


def until4(pred, timeout=30, tries=200):
    for _ in range(tries):
        m = recv4(timeout)
        if m is None:
            return None
        if pred(m):
            return m
    return None


s = send4(cmd='initialize')
until4(lambda m: m.get('seq') == s)
# Line 3 is armed and the loop runs 40 passes, so 40 stops are owed.
s = send4(cmd='setBreakpoints', path=BAS4, lines=[3])
r = until4(lambda m: m.get('seq') == s)
check('the traffic fixture arms its line', r is not None and r.get('lines') == [3], str(r))
s = send4(cmd='launch', stopAtEntry=False)
until4(lambda m: m.get('seq') == s)

# THE TRAFFIC HAS TO ARRIVE WHILE THE PROGRAM RUNS, and answering a stop is not
# that. The reader deliberately does not nudge a VM that is parked in the seam
# (the FVMParked guard in TDebugProto.InterruptRun, the 2026-09-15 repair --
# named rather than numbered: this line cited :1388 for one day, which is a
# different routine, and check-crossrefs.py validates a path and never a line),
# so every `continue`
# lands on a stopped program and sets no interrupt at all. Written that way first,
# this case PASSED against the binary that loses a quarter of its hits -- a test
# that cannot fail, which is the class this suite exists to refuse.
#
# So a second thread sends an unrelated frame every half millisecond while the
# program is running. `ping` is not a command this host knows; it is answered with
# a refusal, changes no state, and its only effect is the one that matters -- the
# reader parses a line and nudges the VM. That nudge is what used to land on the
# armed boundary and erase the hit.
#
# Its seq numbers start at 900000 so they cannot collide with the session's, and
# it writes straight to the socket rather than through send4, which would race on
# the shared counter.
noise_stop = threading.Event()


def noise4():
    n = 900000
    while not noise_stop.is_set():
        n += 1
        try:
            conn4.sendall((json.dumps({'seq': n, 'cmd': 'ping'}) + chr(10)).encode('utf-8'))
        except Exception:
            return
        time.sleep(0.0005)


hits = 0
gone4 = False
noise_thread = threading.Thread(target=noise4, daemon=True)
noise_thread.start()
for _ in range(120):
    ev = until4(lambda m: m.get('event') in ('stopped', 'exited'), timeout=20)
    if ev is None:
        break
    if ev.get('event') == 'exited':
        gone4 = True
        break
    if ev.get('reason') == 'breakpoint' and ev.get('line') == 3:
        hits += 1
    s = send4(cmd='continue')
    until4(lambda m: m.get('seq') == s, timeout=20)

noise_stop.set()
noise_thread.join(timeout=2)
check('a hot breakpoint keeps every hit while frames arrive mid-run', hits == 40,
      '%d of 40' % hits)
check('and the program then exits', gone4)
out4, _ = proc4.communicate(timeout=60)
check('having done all forty passes of its own work',
      b't=820' in out4.replace(b'\r\n', b'\n'), repr(out4[:40]))
conn4.close()
srv4.close()

# ---------------------------------------------------------------------------
# A STEP ASKED FOR AFTER A PAUSE.
#
# The file sends no step command at all today -- `stepOver`, `stepInto` and
# `stepOut` appear once between them, in the capabilities check. The pending step
# was guarded out by the same `if (not stop)` as the armed line, and a host cannot
# repair that half from outside: FDbgMode is private to the VM with no accessor.
#
# THE SENTINEL GOES BACK FIRST (2026-10-08). This session reuses BAS2, and the
# second session created GO2 to release its own run and never removed it -- so
# here the `while` loop ended at once and `pause` raced a 1000-pass `for` to the
# end of the program. It lost once in the Linux VM's full runs of 2026-10-08
# ("the loop fixture pauses" FAIL), the oversleep the sentinel was introduced to
# survive. With GO2 gone the program cannot finish on its own; this session ends
# it with `disconnect terminate:true`, and the wait below kills it if a failed
# check left it running.
# ---------------------------------------------------------------------------
if os.path.exists(GO2):
    os.remove(GO2)
srv5 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv5.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv5.bind(('127.0.0.1', 0))
srv5.listen(1)
port5 = srv5.getsockname()[1]
proc5 = subprocess.Popen([EXE, 'debug', '--port', str(port5), BAS2],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv5.settimeout(10)
conn5, _ = srv5.accept()
conn5.settimeout(30)

seq5 = [0]
buf5 = [b'']


def send5(**kw):
    seq5[0] += 1
    kw['seq'] = seq5[0]
    conn5.sendall((json.dumps(kw) + '\n').encode('utf-8'))
    return seq5[0]


def recv5(timeout=30):
    conn5.settimeout(timeout)
    while b'\n' not in buf5[0]:
        try:
            chunk = conn5.recv(65536)
        except socket.timeout:
            return None
        if not chunk:
            return None
        buf5[0] += chunk
    line, buf5[0] = buf5[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


def until5(pred, timeout=30, tries=200):
    for _ in range(tries):
        m = recv5(timeout)
        if m is None:
            return None
        if pred(m):
            return m
    return None


s = send5(cmd='initialize')
until5(lambda m: m.get('seq') == s)
s = send5(cmd='setBreakpoints', path=BAS2, lines=[])
until5(lambda m: m.get('seq') == s)
s = send5(cmd='launch', stopAtEntry=False)
until5(lambda m: m.get('seq') == s)

s = send5(cmd='pause')
until5(lambda m: m.get('seq') == s, timeout=15)
paused = until5(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
check('the loop fixture pauses', paused is not None and paused.get('event') == 'stopped',
      str(paused))

if paused and paused.get('event') == 'stopped':
    s = send5(cmd='stepOver')
    r = until5(lambda m: m.get('seq') == s, timeout=15)
    check('stepOver is accepted after a pause', r is not None and r.get('ok') is True, str(r))
    ev = until5(lambda m: m.get('event') in ('stopped', 'exited'), timeout=15)
    # The step must land, and land as a STEP. Before the precedence repair the
    # host was handed `pause` here -- the step had been skipped and the editor was
    # told its Step Over did not happen.
    check('a step after a pause stops, and says it was a step',
          ev is not None and ev.get('event') == 'stopped' and ev.get('reason') == 'step',
          str(ev))
    if ev and ev.get('event') == 'stopped':
        s = send5(cmd='disconnect', terminate=True)
        until5(lambda m: m.get('seq') == s, timeout=10)

try:
    proc5.wait(timeout=30)
except Exception:
    proc5.kill()
conn5.close()
srv5.close()

# ---------------------------------------------------------------------------
# A FRAME IN THE SAME SEGMENT AS `launch`.
#
# An editor that arms its breakpoints as it starts writes `launch` and
# `setBreakpoints` back to back, and TCP is free to hand both to one read. Until
# 2026-09-18 the second was stranded for the whole run: TDbgReader nudges the VM
# through FRunVM, FRunVM is nil until the first stop assigns it, so the nudge was
# a no-op and no later boundary could re-derive the frame. No reply, no error, no
# event -- an editor waiting on that seq waited for ever.
#
# Measured before the repair: the reply to `launch` arrived, seq 3 never did, a
# five-pass loop stopped zero times, and the program ran to completion.
#
# The two frames go out in ONE sendall deliberately. Sending them separately
# usually works, because the reader is normally quick enough to have taken the
# first before the second arrives -- which is exactly how this stayed invisible.
# ---------------------------------------------------------------------------
BAS6 = os.path.join(WORK, 'segment.bas')
with open(BAS6, 'w', newline='\n') as f:
    f.write('t = 0\nfor i = 1 to 5\n  t = t + i\nnext\nprintln "t="; t\nend\n')

srv6 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv6.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv6.bind(('127.0.0.1', 0))
srv6.listen(1)
port6 = srv6.getsockname()[1]
proc6 = subprocess.Popen([EXE, 'debug', '--port', str(port6), BAS6],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE)
srv6.settimeout(10)
conn6, _ = srv6.accept()
conn6.settimeout(30)
buf6 = [b'']


def recv6(timeout=30):
    conn6.settimeout(timeout)
    while b'\n' not in buf6[0]:
        try:
            chunk = conn6.recv(65536)
        except socket.timeout:
            return None
        if not chunk:
            return None
        buf6[0] += chunk
    line, buf6[0] = buf6[0].split(b'\n', 1)
    return json.loads(line.decode('utf-8'))


conn6.sendall((json.dumps({'seq': 1, 'cmd': 'initialize'}) + chr(10)).encode('utf-8'))
while True:
    m = recv6()
    if m is None or m.get('seq') == 1:
        break

wire6 = (json.dumps({'seq': 2, 'cmd': 'launch', 'stopAtEntry': False}) + chr(10) +
         json.dumps({'seq': 3, 'cmd': 'setBreakpoints', 'path': BAS6, 'lines': [3]}) + chr(10))
conn6.sendall(wire6.encode('utf-8'))

answered6 = False
hits6 = 0
gone6 = False
for _ in range(60):
    m = recv6(timeout=20)
    if m is None:
        break
    if m.get('seq') == 3:
        answered6 = True
        check('the installed set comes back for the stranded frame',
              m.get('lines') == [3], str(m))
    if m.get('event') == 'stopped' and m.get('line') == 3:
        hits6 += 1
        conn6.sendall((json.dumps({'seq': 90, 'cmd': 'continue'}) + chr(10)).encode('utf-8'))
    if m.get('event') == 'exited':
        gone6 = True
        break

check('a frame sent with launch is answered, not stranded', answered6)
check('and its breakpoint fires every pass', hits6 == 5, '%d of 5' % hits6)
check('and the program exits', gone6)
out6, _ = proc6.communicate(timeout=60)
check('with its own work done', b't=15' in out6.replace(b'\r\n', b'\n'), repr(out6[:40]))
conn6.close()
srv6.close()

# ---------------------------------------------------------------------------
# A SESSION HELPER, because the four cases below differ only in what they send.
#
# The six sessions above each grew their own copy of this; these four share one
# so that a fix to the framing is a fix to all of them.
# ---------------------------------------------------------------------------
class Wire(object):
    def __init__(self, source, name):
        self.path = os.path.join(WORK, name)
        with open(self.path, 'w', newline='\n') as f:
            f.write(source)
        self.srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(('127.0.0.1', 0))
        self.srv.listen(1)
        port = self.srv.getsockname()[1]
        self.proc = subprocess.Popen(
            [EXE, 'debug', '--port', str(port), self.path],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.srv.settimeout(10)
        self.conn, _ = self.srv.accept()
        self.buf = b''

    def send(self, **kw):
        self.conn.sendall((json.dumps(kw) + chr(10)).encode('utf-8'))

    def raw(self, text):
        """Several frames in ONE segment, which is what an editor's arming looks
        like on the wire and is the window three of these defects lived in."""
        self.conn.sendall(text.encode('utf-8'))

    def recv(self, timeout=30):
        self.conn.settimeout(timeout)
        while b'\n' not in self.buf:
            try:
                chunk = self.conn.recv(65536)
            except socket.timeout:
                return None
            if not chunk:
                return None
            self.buf += chunk
        line, self.buf = self.buf.split(b'\n', 1)
        return json.loads(line.decode('utf-8'))

    def init(self):
        self.send(seq=1, cmd='initialize')
        while True:
            m = self.recv()
            if m is None or m.get('seq') == 1:
                return

    def close(self):
        try:
            self.proc.kill()
        except Exception:
            pass
        try:
            self.conn.close()
        except Exception:
            pass
        self.srv.close()


# ---------------------------------------------------------------------------
# A FRAME ARRIVING ON A LINE ARMED WITH A CONDITION THAT IS FALSE.
#
# The ordinary "stop when i = 5000" mark, on a line the program is running
# through. Between ff9cd0e and 2026-09-18 this stranded the editor's whole
# queue for the rest of the run.
#
# The mechanism, because it is worth knowing and nothing else in this file
# reaches it: the engine consumes the interrupt flag at the boundary in one
# InterlockedExchange, then reports the boundary under its most specific fact --
# the armed line -- so the reason is `breakpoint`, not `pause`. The host's drain
# was keyed on `AReason = srPause`, so it did not run; the condition was false,
# so the host resumed; and the flag was already spent, so no later boundary
# could re-derive the frame. The `pause` was never read, never answered, and
# every frame queued behind it died with it.
#
# Measured against the build before the repair: no ack, no `stopped`, program
# ran to completion, three runs of three. Against ff9cd0e^ the same script is
# answered in 0.00 s -- which is what makes it a regression and not a gap.
# ---------------------------------------------------------------------------
# NO CLOCK IN THIS SESSION, AND NO BOUNDARY LEFT UNARMED. Both halves are
# load-bearing, and each was learned by getting it wrong.
#
# A first draft slept one second and hoped the program was still running. It
# passed on Windows and on an idle VM and went red inside scripts/test.sh under
# the load of a full runner -- a flake, and a flake is a test on its way to being
# switched off.
#
# A second draft was deterministic and CAUGHT NOTHING: a mutation restoring the
# reason-keyed drain passed it. Taking the sleep out had taken the defect's reach
# with it. Resuming from a stop on line 2, the very next boundary is the `for` on
# line 3 -- unarmed -- so the interrupt arrived as `srPause`, which is the one
# reason the broken drain did handle. The sleep had been doing real work: it put
# the program deep inside the loop, where the only boundary is the armed one.
#
# So: line 2 carries an unconditional mark, purely to get a stop the program
# cannot miss. From that stop the set is REPLACED with lines 3 and 4 -- the `for`
# and the loop body, which between them are every boundary reachable after the
# resume -- each with a condition that is never true. `next` is a block
# terminator and carries no boundary, so there is no third. Whenever the frame
# lands, the reason is `breakpoint`, never `pause`.
#
# Then `continue` and `pause` go out in ONE segment. The parked loop takes
# `continue` and breaks -- it stops reading the moment a frame resumes the
# program -- so the `pause` is still queued when the VM starts running again.
#
# IT WORKS WHETHER OR NOT THE NUDGE LANDS, which is the last thing that could
# have made it timing-dependent. If the reader nudges after the VM has left the
# park, the interrupt fires at the next boundary. If it nudges while FVMParked is
# still set, there is no interrupt at all -- and the armed line brings the host to
# the boundary anyway, where the drain finds the frame. Both paths stop.
#
# WATCHED FAILING: with `if FState = dbgRunning` put back to
# `if (AReason = srPause) and (FState = dbgRunning)`, this session goes red and
# the other nine stay green.
w7 = Wire('rem every boundary after the resume is armed, and every condition false\n'
          't = 0\n'
          'for i = 1 to 50000\n'
          '  t = t + 1\n'
          'next\n'
          'println "t="; t\n'
          'end\n', 'falsecond.bas')
w7.init()
w7.send(seq=2, cmd='setBreakpoints', path=w7.path, lines=[2], conditions=[''])
acked7 = False
for _ in range(10):
    m = w7.recv(timeout=10)
    if m is None:
        break
    if m.get('seq') == 2:
        acked7 = True
        break
check('the synchronising mark is installed', acked7)

w7.send(seq=3, cmd='launch', stopAtEntry=False)
at2 = None
for _ in range(20):
    m = w7.recv(timeout=20)
    if m is None or m.get('event') == 'exited':
        break
    if m.get('event') == 'stopped' and m.get('line') == 2:
        at2 = m
        break
check('it stops before the loop', at2 is not None, str(at2))

# Every boundary from here on is armed, and every condition is false.
w7.send(seq=4, cmd='setBreakpoints', path=w7.path, lines=[3, 4],
        conditions=['i = -1', 'i = -1'])
armed7 = False
for _ in range(10):
    m = w7.recv(timeout=10)
    if m is None:
        break
    if m.get('seq') == 4:
        armed7 = m.get('lines') == [3, 4]
        break
check('the false-condition marks replace it', armed7)

# ONE SEGMENT, both frames. See the note above for why this is the whole trick.
w7.raw(json.dumps({'seq': 5, 'cmd': 'continue'}) + chr(10) +
       json.dumps({'seq': 6, 'cmd': 'pause'}) + chr(10))

paused7 = False
stopped7 = None
for _ in range(40):
    m = w7.recv(timeout=20)
    if m is None:
        break
    if m.get('seq') == 6:
        paused7 = m.get('ok') is True
    if m.get('event') == 'stopped':
        stopped7 = m
        break
    if m.get('event') == 'exited':
        break

check('a pause colliding with a false-condition mark is answered', paused7)
check('and it stops the program', stopped7 is not None,
      'no stopped event -- the frame was stranded')
check('and the stop says it was the pause',
      (stopped7 or {}).get('reason') == 'pause', str(stopped7))
# AND IT STOPPED AT AN ARMED LINE, which is the assertion that makes this session
# sensitive to the drain running at the RIGHT boundary rather than eventually.
# Without it, a host that re-nudges on every resume still answers the pause --
# at the first UNARMED boundary, which here is the println after the loop, 50000
# iterations and a second and a quarter later. Answered late at the wrong place
# is a different thing from answered, and only the line says which happened.
check('at the armed boundary, not whenever the loop happens to end',
      (stopped7 or {}).get('line') in (3, 4), str(stopped7))
w7.close()

# ---------------------------------------------------------------------------
# A STEP IN FLIGHT WHEN THE HOST IS CALLED FOR SOMETHING ELSE.
#
# `stepOver` a line that calls a function, with a mark inside that function
# whose condition is false. The host is called at a boundary in the middle of
# the step, declines the hit, and resumes -- and until 2026-09-18 it resumed by
# returning daRun, which the engine reads as "the user pressed Continue" and
# which clears the pending step. The step was annihilated and the program ran
# to its end with no `stopped` event.
#
# DELIBERATELY NOT A RACE. The socket-traffic shape of this defect exists too --
# one unrelated frame 0.5 s into the call does the same thing -- but it is
# timing-dependent and a timing-dependent test is a flake waiting to be
# disabled. A false condition on a line inside the call reaches the identical
# code path with no second thread and no sleep, 100% of the time.
#
# PRE-EXISTING, not a regression: measured identically against ff9cd0e^.
# ---------------------------------------------------------------------------
w8 = Wire('rem a step-over across a call with a boundary inside it\n'
          'function slow() local s, j\n'
          '  s = 0\n'
          '  for j = 1 to 2000\n'
          '    s = s + 1\n'
          '  next\n'
          '  return s\n'
          'endfunction\n'
          'a = 1\n'
          'b = slow()\n'
          'c = 2\n'
          'println "c="; c\n'
          'end\n', 'stepover.bas')
w8.init()
w8.send(seq=2, cmd='setBreakpoints', path=w8.path, lines=[5, 10],
        conditions=['j = -1', ''])
w8.recv(timeout=10)
w8.send(seq=3, cmd='launch', stopAtEntry=False)

at10 = None
for _ in range(40):
    m = w8.recv(timeout=20)
    if m is None or m.get('event') == 'exited':
        break
    if m.get('event') == 'stopped' and m.get('line') == 10:
        at10 = m
        break
check('the unconditional mark on the call line stops', at10 is not None, str(at10))

w8.send(seq=4, cmd='stepOver')
stepped8 = None
for _ in range(40):
    m = w8.recv(timeout=25)
    if m is None:
        break
    if m.get('event') == 'stopped':
        stepped8 = m
        break
    if m.get('event') == 'exited':
        break

check('a step over a call survives a boundary inside the call',
      stepped8 is not None, 'no stop -- the step was cancelled mid-flight')
check('and it lands on the next line, as a step',
      (stepped8 or {}).get('line') == 11 and
      (stepped8 or {}).get('reason') == 'step', str(stepped8))
w8.close()

# ---------------------------------------------------------------------------
# A `pause` IN THE SAME SEGMENT AS `launch`.
#
# c8b8ee6 taught the entry boundary to drain that queue, so the frame is read
# and answered `ok:true` -- and then the entry resume, which asked only about
# FPendingArm and ArmedAt, threw the decision away. The interrupt the pause had
# just set fired at the next boundary, whose drain cleared FPauseWanted as its
# first statement, and the program ran to completion. Measured at 42.66 s to
# exit with no `stopped` event; before c8b8ee6 the same frame got no reply at
# all, so the day's work turned silence into a false `ok`.
# ---------------------------------------------------------------------------
w9 = Wire('rem a pause that arrives before the program draws breath\n'
          't = 0\n'
          'for i = 1 to 200000\n'
          '  t = t + 1\n'
          'next\n'
          'println "t="; t\n'
          'end\n', 'entrypause.bas')
w9.init()
w9.raw(json.dumps({'seq': 2, 'cmd': 'launch', 'stopAtEntry': False}) + chr(10) +
       json.dumps({'seq': 3, 'cmd': 'pause'}) + chr(10))

acked9 = False
stopped9 = None
for _ in range(40):
    m = w9.recv(timeout=20)
    if m is None:
        break
    if m.get('seq') == 3:
        acked9 = m.get('ok') is True
    if m.get('event') == 'stopped':
        stopped9 = m
        break
    if m.get('event') == 'exited':
        break

check('a pause sent with launch is answered', acked9)
check('and an answered pause actually stops the program', stopped9 is not None,
      'ok:true and then nothing -- the decision was dropped')
check('and it stops as a pause', (stopped9 or {}).get('reason') == 'pause',
      str(stopped9))
w9.close()

# ---------------------------------------------------------------------------
# A `disconnect` WITH `terminate:true` IN THE SAME SEGMENT AS `launch`.
#
# The protocol document is explicit that `terminate` true kills the program.
# The drain answered it `ok:true` and then returned the literal daRun, or fell
# through to `FAction := daRun` below, so the daStop it had decided was thrown
# away either way. An editor that asked for the process to die was left holding
# a live one: measured at 43.36 s, running to normal completion.
#
# The loop is sized so that "it exited" cannot be confused with "it finished":
# unmolested this program runs for far longer than the wait below.
# ---------------------------------------------------------------------------
w10 = Wire('rem a program that does not end soon\n'
           't = 0\n'
           'for i = 1 to 40000000\n'
           '  t = t + 1\n'
           'next\n'
           'println "t="; t\n'
           'end\n', 'entrykill.bas')
w10.init()
w10.raw(json.dumps({'seq': 2, 'cmd': 'launch', 'stopAtEntry': False}) + chr(10) +
        json.dumps({'seq': 3, 'cmd': 'disconnect', 'terminate': True}) + chr(10))

acked10 = False
for _ in range(10):
    m = w10.recv(timeout=10)
    if m is None:
        break
    if m.get('seq') == 3:
        acked10 = m.get('ok') is True
        break
check('a terminating disconnect sent with launch is answered', acked10)

died10 = True
try:
    out10, _ = w10.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    died10 = False
    out10 = b''
check('and the program it asked to kill is dead', died10,
      'still running 20 s after ok:true')
check('and it did not simply run to its end',
      b't=' not in out10.replace(b'\r\n', b'\n'), repr(out10[:40]))
w10.close()

# ---------------------------------------------------------------------------
# `setBreakpoints` IS PER FILE, and the host decides which file by `path`.
#
# Until 2026-10-05 the handler never read `path`: a frame naming ANOTHER file
# replaced this file's whole set, so an editor arming several open files
# installed the last one's marks here -- a stop on a line never marked in this
# file and none on the line that was.
#
# The two failure modes pull in opposite directions, and this session pins BOTH:
#   * a frame for another file must not touch this file's set (the defect);
#   * a frame for THIS file spelled differently must still land, because a
#     strict string compare would turn every breakpoint off in silence -- a dead
#     debugger, which is worse than the confused one it would replace.
# The spellings are the ones a real path takes on its way through an editor: a
# `..` detour (both OSes), forward slashes and another case (Windows), and a
# HARD LINK, which no textual rule can see through and which has the same file
# identity on NTFS and on ext4 alike. A symlink is added on Linux, where it needs
# no privilege.
#
# The other file EXISTS, so the refusal is a comparison and not a missing file.
#
# WATCHED FAILING both ways: against the build before the repair, the last two
# checks go red (`lines: [2]`, then a stop on line 2); with the host's file-identity
# comparison removed, the hard-link check goes red and nothing else does.
# ---------------------------------------------------------------------------
w11 = Wire('rem breakpoints for this file and for another\n'
           'a = 1\n'
           'b = 2\n'
           'c = 3\n'
           'println "abc="; a + b + c\n'
           'end\n', 'perfile.bas')
other11 = os.path.join(WORK, 'otherfile.bas')
with open(other11, 'w', newline='\n') as f:
    f.write('rem a different program\nx = 1\ny = 2\nz = 3\nend\n')
d11, n11 = os.path.split(w11.path)
spellings11 = [('a .. detour', os.path.join(d11, '..', os.path.basename(d11), n11))]
if os.name == 'nt':
    spellings11.append(('forward slashes and upper case',
                        w11.path.replace(chr(92), '/').upper()))
hard11 = os.path.join(WORK, 'perfile_hardlink.bas')
if os.path.exists(hard11):
    os.remove(hard11)
os.link(w11.path, hard11)
spellings11.append(('a hard link', hard11))
if os.name != 'nt':
    soft11 = os.path.join(WORK, 'perfile_symlink.bas')
    if os.path.lexists(soft11):
        os.remove(soft11)
    os.symlink(w11.path, soft11)
    spellings11.append(('a symlink', soft11))
w11.init()


def bp11(seq, path, lines):
    w11.send(seq=seq, cmd='setBreakpoints', path=path, lines=lines)
    for _ in range(10):
        m = w11.recv(timeout=10)
        if m is None:
            return None
        if m.get('seq') == seq:
            return m
    return None


seq11 = 2
for label, spelled in spellings11:
    r = bp11(seq11, spelled, [3])
    check('the same file spelled as %s takes its marks' % label,
          r is not None and r.get('ok') is True and r.get('lines') == [3], str(r))
    seq11 += 1
# The canonical spelling, then another file. The last frame for THIS file is [4].
r = bp11(seq11, w11.path, [4])
check('the launched path takes its marks', (r or {}).get('lines') == [4], str(r))
seq11 += 1
r = bp11(seq11, other11, [2])
check('another file is answered, and installs nothing here',
      r is not None and r.get('ok') is True and r.get('lines') == [], str(r))
seq11 += 1

w11.send(seq=seq11, cmd='launch', stopAtEntry=False)
first11 = None
for _ in range(40):
    m = w11.recv(timeout=20)
    if m is None or m.get('event') == 'exited':
        break
    if m.get('event') == 'stopped':
        first11 = m
        break
check('the other file did not replace this one: it stops at 4, not 2',
      (first11 or {}).get('line') == 4 and
      (first11 or {}).get('reason') == 'breakpoint', str(first11))
w11.close()

# ---------------------------------------------------------------------------
# stepInto AND stepOut, LANDING ON A MARK WHOSE CONDITION IS FALSE.
#
# Every step on the wire before this was stepOver. Here a conditional mark sits
# exactly where each step LANDS -- the first statement of the function stepped
# into, and the caller's next line stepped out to -- with a condition that is
# false. Until 2026-10-05 the engine reported that boundary as the breakpoint,
# the host declined it, and the step stopped at the boundary AFTER: one line
# late. tests/probe_step.lpr measured all three step kinds at the engine; this
# is the same collision through a real host, with a condition the host
# evaluates. Lines are from the listing below, not from a run:
#   1 rem   2 a = 1   3 b = twice(a)   4 c = b + 1   5 d = c + 1   6 end
#   7 function twice(n) local r   8 r = n * 2   9 return r   10 endfunction
# ---------------------------------------------------------------------------
w12 = Wire('rem steps that land on a false-condition mark\n'
           'a = 1\n'
           'b = twice(a)\n'
           'c = b + 1\n'
           'd = c + 1\n'
           'end\n'
           'function twice(n) local r\n'
           '  r = n * 2\n'
           '  return r\n'
           'endfunction\n', 'stepland.bas')
w12.init()
# 3: unconditional, to get a stop on the call line. 8: the landing of stepInto.
# 4: the landing of stepOut. Both landings carry a condition that is false.
w12.send(seq=2, cmd='setBreakpoints', path=w12.path, lines=[3, 8, 4],
         conditions=['', 'a = 99', 'a = 99'])
w12.recv(timeout=10)
w12.send(seq=3, cmd='launch', stopAtEntry=False)


def stop12(timeout=20):
    for _ in range(40):
        m = w12.recv(timeout=timeout)
        if m is None or m.get('event') == 'exited':
            return None
        if m.get('event') == 'stopped':
            return m
    return None


s12 = stop12()
check('stepland: stops on the call line', (s12 or {}).get('line') == 3, str(s12))
w12.send(seq=4, cmd='stepInto')
s12 = stop12()
check('stepInto lands on the callee\'s first line despite a false mark there',
      (s12 or {}).get('line') == 8 and (s12 or {}).get('reason') == 'step', str(s12))
w12.send(seq=5, cmd='stepOut')
s12 = stop12()
check('stepOut lands on the caller\'s next line despite a false mark there',
      (s12 or {}).get('line') == 4 and (s12 or {}).get('reason') == 'step', str(s12))
w12.close()

# ---------------------------------------------------------------------------
# THE REST OF THE COMMAND SET IN ONE SEGMENT WITH launch, AND FRAMES BEHIND A
# disconnect.
#
# Only setBreakpoints, pause and disconnect had ever been sent with launch. The
# spec's state machine decides every answer below, not a run: stackTrace,
# variables and evaluate are valid only in `stopped`, and a command in the wrong
# state is answered ok:false and never ignored.
#   - launch(stopAtEntry false) + the three: the program is RUNNING when they are
#     read, so all three are refused, each once, naming the state.
#   - launch(stopAtEntry true) + the three: the entry stop is decided at the
#     boundary that reads them, so `stopped` must reach the wire FIRST and the
#     three are then answered against a stopped program. A stack for a program the
#     editor still thinks is running would be the defect; the order is asserted.
#   - disconnect FIRST, queries behind it: until 2026-10-05 the drain broke on the
#     disconnect and the socket closed with them unanswered. Now each is refused
#     before the close. terminate:false lets the program finish without a
#     debugger, so its output is asserted too: 1 + 2 + 3 = 6.
# The fixture's line 2 has not run at entry, so `total + 1` there is 0 + 1 = 1.
# ---------------------------------------------------------------------------
ENTRYSEG = ('rem the rest of the command set in the entry segment\n'
            'total = 0\n'
            'for i = 1 to 3\n'
            '  total = total + i\n'
            'next\n'
            'println "total="; total\n'
            'end\n')
QUERIES = [{'seq': 11, 'cmd': 'stackTrace'},
           {'seq': 12, 'cmd': 'variables', 'frame': 0},
           {'seq': 13, 'cmd': 'evaluate', 'frame': 0, 'expr': 'total + 1'}]


def seg13(w, frames):
    w.raw(''.join(json.dumps(f) + chr(10) for f in frames))


def collect13(w, until_exit=True, then=None):
    """Everything on the wire, in order, until exited or the socket closes."""
    seen = []
    for _ in range(60):
        m = w.recv(timeout=15)
        if m is None:
            seen.append('CLOSED')
            break
        seen.append(m)
        if then and m.get('event') == 'stopped':
            seg13(w, then)
            then = None
        if until_exit and m.get('event') == 'exited':
            break
    return seen


def answers13(seen, seq):
    return [m for m in seen if isinstance(m, dict) and m.get('seq') == seq]


# (a) launch without an entry stop, then the three
w13 = Wire(ENTRYSEG, 'entryseg_a.bas')
w13.init()
seg13(w13, [{'seq': 10, 'cmd': 'launch', 'stopAtEntry': False}] + QUERIES)
seen = collect13(w13)
for sq, name in ((11, 'stackTrace'), (12, 'variables'), (13, 'evaluate')):
    a = answers13(seen, sq)
    check('entry segment: %s with a running launch is answered once' % name, len(a) == 1, str(a))
    check('  and refused, naming the state', a and a[0].get('ok') is False and
          'only while stopped' in a[0].get('error', ''), str(a))
check('  and the program still runs to its end',
      any(isinstance(m, dict) and m.get('event') == 'exited' for m in seen), str(seen[-1:]))
w13.close()

# (b) launch WITH an entry stop, then the three: stopped first, then real answers
w13 = Wire(ENTRYSEG, 'entryseg_b.bas')
w13.init()
seg13(w13, [{'seq': 10, 'cmd': 'launch', 'stopAtEntry': True}] + QUERIES)
seen = collect13(w13, then=[{'seq': 20, 'cmd': 'continue'}])
pos_stop = next((i for i, m in enumerate(seen)
                 if isinstance(m, dict) and m.get('event') == 'stopped'), None)
for sq, name in ((11, 'stackTrace'), (12, 'variables'), (13, 'evaluate')):
    a = answers13(seen, sq)
    pos = next((i for i, m in enumerate(seen) if isinstance(m, dict) and m.get('seq') == sq), None)
    check('entry segment: %s with an entry-stop launch is answered once, ok' % name,
          len(a) == 1 and a[0].get('ok') is True, str(a))
    check('  and only AFTER the stopped event it answers about',
          pos_stop is not None and pos is not None and pos_stop < pos, 'stopped@%r answer@%r' % (pos_stop, pos))
ev = answers13(seen, 13)
check('  and evaluate sees the program before line 2: total + 1 = 1',
      ev and ev[0].get('result') == '1', str(ev))
w13.close()

# (c) at a stop: disconnect FIRST, the three behind it
w13 = Wire(ENTRYSEG, 'entryseg_c.bas')
w13.init()
seg13(w13, [{'seq': 10, 'cmd': 'launch', 'stopAtEntry': True}])
seen = collect13(w13, until_exit=False,
                 then=[{'seq': 30, 'cmd': 'disconnect', 'terminate': False}] + QUERIES)
check('behind a disconnect: the disconnect is answered ok',
      [m.get('ok') for m in answers13(seen, 30)] == [True], str(seen))
for sq, name in ((11, 'stackTrace'), (12, 'variables'), (13, 'evaluate')):
    a = answers13(seen, sq)
    check('behind a disconnect: %s is refused once, not dropped' % name,
          len(a) == 1 and a[0].get('ok') is False and 'after disconnect' in a[0].get('error', ''),
          str(a))
check('  and then the socket closes', seen and seen[-1] == 'CLOSED', str(seen[-1:]))
try:
    out13, _ = w13.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w13.proc.kill()
    out13 = b''
check('  and a terminate:false disconnect lets the program finish: total=6',
      b'total=6' in out13.replace(b'\r\n', b'\n'), repr(out13[:60]))
w13.close()

# (d) in the entry segment itself: launch, disconnect, a query behind it
w13 = Wire(ENTRYSEG, 'entryseg_d.bas')
w13.init()
seg13(w13, [{'seq': 10, 'cmd': 'launch', 'stopAtEntry': False},
            {'seq': 30, 'cmd': 'disconnect', 'terminate': False},
            {'seq': 11, 'cmd': 'stackTrace'}])
seen = collect13(w13, until_exit=False)
a = answers13(seen, 11)
check('entry segment: a query behind launch+disconnect is refused once',
      len(a) == 1 and a[0].get('ok') is False and 'after disconnect' in a[0].get('error', ''), str(a))
w13.close()

# ---------------------------------------------------------------------------
# A NAME IS SHOWN AS THE SCRIPT SPELLED IT (ledger r3).
#
# The lexer folds every identifier, because the language is case-insensitive,
# and until 2026-10-07 the fold was the only text that survived: a function the
# header spelled `Greet$` came back in stackTrace as `greet$`, and every variable
# in the pane was lowercase whatever the author wrote. The spelling is kept now
# beside the name, for display only. Every expected string below is copied from
# the fixture's own text, not from a run:
#   * the frame is named by the HEADER's spelling, `Greet$` -- not the call's
#     `GREET$` on line 9, which is the spelling a first-occurrence rule would pick;
#   * a global is shown as its FIRST appearance spells it (`myCounter`, line 2),
#     and `Hits`, first written inside the function body, is a global too;
#   * a parameter and a `local` keep theirs (`Who$`, `Shout$`);
#   * and evaluating a name spelled ANOTHER way still finds it -- identity is the
#     folded name, and the spelling must not have become something compared.
# ---------------------------------------------------------------------------
SPELL = ('rem r3: names are shown as the script spelled them\n'   # 1
         'myCounter = 1\n'                                       # 2
         'function Greet$(Who$) local Shout$\n'                  # 3
         '  Shout$ = Who$ + "!"\n'                               # 4
         '  Hits = 1\n'                                          # 5
         '  println Shout$\n'                                    # 6
         '  return Shout$\n'                                     # 7
         'endfunction\n'                                         # 8
         'r$ = GREET$("hi")\n'                                   # 9
         'println "done"\n'                                      # 10
         'end\n')                                                # 11
w14 = Wire(SPELL, 'spelling.bas')
w14.init()


def ask14(seq, **kw):
    w14.send(seq=seq, **kw)
    for _ in range(60):
        m = w14.recv(timeout=15)
        if m is None or m.get('seq') == seq:
            return m
    return None


ask14(10, cmd='setBreakpoints', path=w14.path, lines=[6])
ask14(11, cmd='launch', stopAtEntry=False)
ev14 = None
for _ in range(60):
    m = w14.recv(timeout=15)
    if m is None or m.get('event') in ('stopped', 'exited'):
        ev14 = m
        break
check('spelling: stopped inside Greet$ on line 6',
      ev14 is not None and ev14.get('event') == 'stopped' and ev14.get('line') == 6, str(ev14))
r = ask14(12, cmd='stackTrace')
fr = [f.get('name') for f in (r or {}).get('frames', [])]
check('spelling: the frame is named as its header spells it, Greet$',
      fr == ['Greet$', '(main)'], str(fr))
r = ask14(13, cmd='variables', frame=0)
vs = sorted((v['name'], v['scope']) for v in (r or {}).get('variables', []))
check('spelling: every variable as the script wrote it',
      vs == sorted([('Who$', 'local'), ('Shout$', 'local'), ('myCounter', 'global'),
                    ('Hits', 'global'), ('r$', 'global')]), str(vs))
a = ask14(14, cmd='evaluate', frame=0, expr='MYCOUNTER')
check('spelling: a global evaluated under another spelling is still found',
      a is not None and a.get('ok') and '%s:%s' % (a.get('kind'), a.get('result')) == 'int:1', str(a))
a = ask14(15, cmd='evaluate', frame=0, expr='who$')
check('spelling: and so is a local',
      a is not None and a.get('ok') and '%s:%s' % (a.get('kind'), a.get('result')) == 'string:hi', str(a))
ask14(16, cmd='continue')
for _ in range(60):
    m = w14.recv(timeout=15)
    if m is None or m.get('event') == 'exited':
        break
try:
    out14, _ = w14.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w14.proc.kill()
    out14 = b''
check('spelling: and the program did its own work',
      b'hi!\ndone\n' in out14.replace(b'\r\n', b'\n'), repr(out14[:60]))
w14.close()

# ---------------------------------------------------------------------------
# A CONSTANT OF A ROUTINE (2026-12-30) leaves nothing in the running program, and
# one of the program must not answer for a local that hides it. In `reduced` RATE
# is 0.05, Z is 2 and LEVEL is the local; in the program they are 0.1, 9 and 10.
# In `other`, K is a local, although it is a constant of `reduced`.
# ---------------------------------------------------------------------------
OWN = ('const RATE = 0.1, LEVEL = 10\n'                  # 1
       'z = 9\n'                                        # 2
       'function reduced(price, n = 1) local level = 4\n'   # 3
       'const RATE = 0.05, Z = 2, K = 7\n'              # 4
       '  r = price * RATE\n'                           # 5
       '  return other(r)\n'                            # 6
       'end function\n'                                 # 7
       'function other(k)\n'                            # 8
       '  return k\n'                                   # 9
       'end function\n'                                 # 10
       'println reduced(200)\n'                         # 11
       'end\n')                                         # 12
w16 = Wire(OWN, 'own_const.bas')
w16.init()


def ask16(seq, **kw):
    w16.send(seq=seq, **kw)
    for _ in range(60):
        m = w16.recv(timeout=15)
        if m is None or m.get('seq') == seq:
            return m
    return None


def stop16():
    for _ in range(60):
        m = w16.recv(timeout=15)
        if m is None or m.get('event') in ('stopped', 'exited'):
            return m
    return None


def ev16(seq, expr, frame=0):
    a = ask16(seq, cmd='evaluate', frame=frame, expr=expr) or {}
    return '%s:%s' % (a.get('kind'), a.get('result')) if a.get('ok') else 'error:%s' % a.get('error')


r = ask16(10, cmd='setBreakpoints', path=w16.path, lines=[3, 5, 6, 9, 11],
          conditions=['', 'RATE < 0.06 and K = 7', 'RATE > 0.06', 'k = 10', 'K = 7'])
check('own const: a condition may use it, on a line of its routine only',
      (r or {}).get('lines') == [5, 6, 9, 11] and [x.get('line') for x in (r or {}).get('rejected', [])] == [11],
      str(r))
check("  and outside it the refusal says whose it is",
      "'K' is a constant of 'reduced', and is not known outside it" in str((r or {}).get('rejected')), str(r))
ask16(11, cmd='launch', stopAtEntry=False)
m = stop16()      # line 11, whose condition was refused, stops always
check('own const: outside, first', (m or {}).get('line') == 11, str(m))
check("  the program's constant", ev16(12, 'RATE') == 'number:0.1', ev16(13, 'RATE'))
ask16(14, cmd='continue')
m = stop16()
check('own const: the condition that is true with it stops', (m or {}).get('line') == 5, str(m))
for i, (expr, want) in enumerate((('RATE', 'number:0.05'), ('Z', 'int:2'), ('K + 1', 'int:8'), ('level', 'int:4'))):
    g = ev16(20 + i, expr)
    check('own const: %s in its routine is %s' % (expr, want), g == want, g)
g = ev16(30, 'z', 1)
check('own const: Z one frame out is the variable', g == 'int:9', g)
ask16(31, cmd='continue')
m = stop16()
check('own const: the condition that is false with it does not stop on 6; a local called K stops on 9',
      (m or {}).get('line') == 9, str(m))
g = ev16(32, 'K')
check("own const: and is the local, not the other routine's constant", g in ('int:10', 'number:10'), g)
g = ev16(33, 'K', 1)
check('own const: which one frame out is the constant', g == 'int:7', g)
ask16(34, cmd='continue')
stop16()
try:
    out16, _ = w16.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w16.proc.kill()
    out16 = b''
check('own const: and the program did its own work', out16.replace(b'\r\n', b'\n') == b'10\n', repr(out16[:60]))
w16.close()

# ---------------------------------------------------------------------------
# n5 (2026-10-08): THE LAST THREE CLAUSES OF A LEDGER ITEM ABOUT THIS HOST.
# Every expected value below is the spec's sentence, quoted beside it, and not a
# run's output:
#   * `initialize` "must be the first frame. Nothing else is answered before
#     it", and "a command sent in the wrong state is answered ok:false ...
#     never ignored". This host answered whatever came first, and a `launch`
#     before `initialize` started the program the moment `initialize` came.
#   * `error` carries `text` -- the spec's own example has one. Ours was blank.
#   * `trace` is how "a BREAKPOINT STATEMENT in the source" is reported, "rather
#     than on stdout" -- this host wrote it to stderr instead, and an editor
#     showed nothing.
#   * `continued` is for "a resume the editor did not ask for"; this host makes
#     none after a `stopped`, and pins that it sends none (see TDebugProto.Trace
#     in host/console/phosphor.lpr for the argument).
# ---------------------------------------------------------------------------
GATE = ('rem n5: nothing is answered before initialize\n'   # 1
        'println "ran"\n'                                    # 2
        'end\n')                                             # 3
w15 = Wire(GATE, 'gate.bas')


def ask15(seq, **kw):
    w15.send(seq=seq, **kw)
    for _ in range(60):
        m = w15.recv(timeout=15)
        if m is None or m.get('seq') == seq:
            return m
    return None


for sq, cmd, kw in ((1, 'setBreakpoints', {'path': w15.path, 'lines': [2]}),
                    (2, 'launch', {'stopAtEntry': False}),
                    (3, 'stackTrace', {}),
                    (4, 'pause', {})):
    a = ask15(sq, cmd=cmd, **kw)
    check('n5 gate: %s before initialize is refused, naming initialize' % cmd,
          a is not None and a.get('ok') is False and 'before initialize' in (a.get('error') or ''),
          str(a))
a = ask15(5, cmd='initialize', protocol=1)
check('n5 gate: and then initialize is answered ok', a is not None and a.get('ok') is True, str(a))
check('  and the refused launch did NOT start the program',
      w15.proc.poll() is None, 'exit=%r' % w15.proc.poll())
a = ask15(6, cmd='initialize', protocol=1)
check('n5 gate: a second initialize is refused',
      a is not None and a.get('ok') is False and 'first frame' in (a.get('error') or ''), str(a))
for sq, cmd in ((7, 'pause'), (8, 'continue'), (9, 'stepOver')):
    a = ask15(sq, cmd=cmd)
    check('n5 gate: %s before launch is refused, naming launch' % cmd,
          a is not None and a.get('ok') is False and 'before launch' in (a.get('error') or ''), str(a))
# The second launch is sent AT THE ENTRY STOP, so the host is certain to read it
# while the program exists. Sent straight behind the first, a two-statement
# program finished on Linux before it was drained -- which is how the exit rule
# below was found.
w15.send(seq=10, cmd='launch', stopAtEntry=True)
seen15 = []
for _ in range(60):
    m = w15.recv(timeout=15)
    if m is None:
        break
    seen15.append(m)
    if m.get('event') == 'stopped':
        break
w15.send(seq=11, cmd='launch', stopAtEntry=False)
w15.send(seq=12, cmd='continue')
for _ in range(60):
    m = w15.recv(timeout=15)
    if m is None:
        break
    seen15.append(m)
    if m.get('event') == 'exited':
        break
a10 = [m for m in seen15 if m.get('seq') == 10]
a11 = [m for m in seen15 if m.get('seq') == 11]
check('n5 gate: the first launch is answered ok', [m.get('ok') for m in a10] == [True], str(seen15))
check('  and a second is answered once, refused',
      len(a11) == 1 and a11[0].get('ok') is False and 'only once' in (a11[0].get('error') or ''),
      str(a11))
try:
    out15, _ = w15.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w15.proc.kill()
    out15 = b''
check('  and the program ran exactly once',
      out15.replace(b'\r\n', b'\n') == b'ran\n', repr(out15[:60]))
w15.close()

# A FRAME READ BUT NOT YET ANSWERED WHEN THE PROGRAM ENDS IS ANSWERED. The stop is
# on the LAST statement, so after `continue` there is no boundary left to drain
# at: the two frames behind it in the same segment can only be answered by the
# exit. "Every request gets exactly one response"; `disconnect` is valid in every
# state, so it is answered ok, and the query is refused.
LAST = ('rem n5: frames queued behind the last statement\n'   # 1
        'println "a"\n'                                       # 2
        'println "b"\n')                                      # 3
w18 = Wire(LAST, 'last18.bas')
w18.init()
w18.send(seq=2, cmd='setBreakpoints', path=w18.path, lines=[3])
w18.send(seq=3, cmd='launch', stopAtEntry=False)
seen18 = []
for _ in range(60):
    m = w18.recv(timeout=15)
    if m is None:
        break
    seen18.append(m)
    if m.get('event') in ('stopped', 'exited'):
        break
check('n5 exit: the program stops on its last statement, line 3',
      seen18 and seen18[-1].get('event') == 'stopped' and seen18[-1].get('line') == 3, str(seen18))
w18.raw(json.dumps({'seq': 4, 'cmd': 'continue'}) + chr(10) +
        json.dumps({'seq': 5, 'cmd': 'stackTrace'}) + chr(10) +
        json.dumps({'seq': 6, 'cmd': 'disconnect', 'terminate': False}) + chr(10))
after18 = []
for _ in range(60):
    m = w18.recv(timeout=15)
    if m is None:
        break
    after18.append(m)
a5 = [m for m in after18 if m.get('seq') == 5]
a6 = [m for m in after18 if m.get('seq') == 6]
check('n5 exit: a query queued behind the last statement is answered once, refused',
      len(a5) == 1 and a5[0].get('ok') is False and 'exited' in (a5[0].get('error') or ''),
      str(after18))
check('  and a disconnect queued there is answered once, ok',
      [m.get('ok') for m in a6] == [True], str(after18))
check('  and the exited event came first',
      any(m.get('event') == 'exited' for m in after18) and a5
      and after18.index(a5[0]) > next(i for i, m in enumerate(after18) if m.get('event') == 'exited'),
      str(after18))
w18.close()

# AN `error` EVENT SAYS WHY -- one session per shape, because each ends it.
for label, frame, want in (('not JSON', 'this is not json', 'did not parse as JSON'),
                           ('an array', '[1, 2]', 'is an array, not a JSON object')):
    w16 = Wire('rem n5: an error event has text\nprintln "ran"\nend\n', 'err16.bas')
    w16.init()
    w16.raw(frame + chr(10))
    e16 = None
    for _ in range(20):
        m = w16.recv(timeout=15)
        if m is None or m.get('event') == 'error':
            e16 = m
            break
    check('n5 error: a frame that is %s ends the session with an error event' % label,
          e16 is not None and e16.get('event') == 'error', str(e16))
    check('  and its text says why: "%s"' % want,
          e16 is not None and want in (e16.get('text') or ''), str(e16))
    w16.close()

# A BREAKPOINT STATEMENT IS A `trace` EVENT -- and the console's again once the
# editor has detached. Line 3 fires under the editor, line 6 after it has gone.
TRACE = ('rem n5: a BREAKPOINT statement under a debugger\n'   # 1
         'trace 1\n'                                            # 2
         'x = 7\n'                                              # 3
         'breakpoint "checkpoint", x, "two"\n'                  # 4
         'println "mid"\n'                                      # 5
         'breakpoint "after detach"\n'                          # 6
         'println "done"\n'                                     # 7
         'end\n')                                               # 8
w17 = Wire(TRACE, 'trace17.bas')
w17.init()
w17.send(seq=2, cmd='setBreakpoints', path=w17.path, lines=[5])
w17.send(seq=3, cmd='launch', stopAtEntry=False)
seen17 = []
for _ in range(60):
    m = w17.recv(timeout=15)
    if m is None:
        break
    seen17.append(m)
    if m.get('event') == 'stopped':
        break
tr = [m for m in seen17 if m.get('event') == 'trace']
st = [m for m in seen17 if m.get('event') == 'stopped']
# The text is the console's report without its "phosphor: file:line: breakpoint: "
# prefix -- docs/language-reference.md#debugging-trace--breakpoint spells the
# operand form `[1]=42 [2]="and a string"`.
check('n5 trace: the BREAKPOINT on line 4 is one trace event',
      len(tr) == 1 and tr[0].get('line') == 4, str(seen17))
check('  carrying the message and the operands as the console renders them',
      tr and tr[0].get('text') == 'checkpoint [1]=7 [2]="two"', str(tr))
check('  and the path of the file it fired in',
      tr and tr[0].get('path') == w17.path, str(tr))
check('  and it comes before the stop on line 5, and nothing resumed unasked',
      tr and st and st[0].get('line') == 5 and seen17.index(tr[0]) < seen17.index(st[0])
      and not any(m.get('event') == 'continued' for m in seen17), str(seen17))
w17.send(seq=4, cmd='disconnect', terminate=False)
try:
    out17, err17 = w17.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w17.proc.kill()
    out17, err17 = b'', b''
err17 = err17.replace(b'\r\n', b'\n')
check('n5 trace: under the editor the BREAKPOINT left stderr alone',
      b'checkpoint' not in err17, repr(err17[:200]))
check('  and after a detach the next one is the console\'s again, on stderr',
      b'breakpoint: after detach\n' in err17, repr(err17[:200]))
check('  and the program\'s own stdout is untouched',
      out17.replace(b'\r\n', b'\n') == b'mid\ndone\n', repr(out17[:60]))
w17.close()

# ---------------------------------------------------------------------------
# THE SECOND ADVERSARIAL ROUND OF 2026-10-08, against the spec's sentences:
#   * "Every request gets exactly one response, carrying the same seq" -- and a
#     line that is "neither an event nor a response" is reported and the
#     receiver disconnects. A seq of 1e300 killed the host (exit 3, fpjson
#     rounding a float), 1.5 was answered as 2, and a missing seq as 0.
#   * "the receiver reports it and disconnects", and a disconnect is "answered
#     ok:true, after which the host closes the socket". Both left the socket
#     open until the program ended -- seconds, or for ever.
#   * A frame over the 1 MB limit ended the session with no event at all.
#   * "One JSON object per line. UTF-8." A string holding bytestr$(255) went
#     out as a raw 0xFF, which no UTF-8 decoder reads.
# The fixture runs about three seconds, so "closed at once" is measured
# against a program that is still running, never against one that ended.
# ---------------------------------------------------------------------------
SLOW = ('rem a program that is still running when the session ends\n'   # 1
        'for i = 1 to 6\n'                                              # 2
        '  x = pause(0.5)\n'                                            # 3
        'next\n'                                                        # 4
        'println "done"\n'                                              # 5
        'end\n')                                                        # 6


def until_close(w, timeout=10):
    """Frames until EOF, and the seconds it took."""
    got, t0 = [], time.time()
    while time.time() - t0 < timeout:
        try:
            m = w.recv(timeout=timeout)
        except OSError:   # a reset IS the close, on Windows, when bytes were unread
            break
        if m is None:
            break
        got.append(m)
    return got, time.time() - t0


for label, frame in (('1e300', '{"seq":1e300,"cmd":"stackTrace"}'),
                     ('1.5', '{"seq":1.5,"cmd":"stackTrace"}'),
                     ('absent', '{"cmd":"stackTrace"}')):
    w19 = Wire(SLOW, 'seq19.bas')
    w19.init()
    w19.raw(frame + chr(10))
    got, secs = until_close(w19)
    errs = [m for m in got if m.get('event') == 'error']
    check('round 2: a seq that is %s is not a request -- an error event says so' % label,
          len(errs) == 1 and 'integer seq' in (errs[0].get('text') or '')
          and not any('seq' in m for m in got), str(got))
    try:
        rc = w19.proc.wait(timeout=20)
    except subprocess.TimeoutExpired:
        w19.proc.kill()
        rc = None
    check('  and the host does not die of it (exit 0, not 3)', rc == 0, 'rc=%r' % rc)
    w19.close()

w20 = Wire(SLOW, 'err20.bas')
w20.init()
w20.send(seq=2, cmd='launch', stopAtEntry=True)
for _ in range(20):
    m = w20.recv(timeout=15)
    if m is None or m.get('event') == 'stopped':
        break
w20.raw('[1]' + chr(10))
got, secs = until_close(w20)
check('round 2: after an error event the socket closes at once, not when the program ends',
      any(m.get('event') == 'error' for m in got) and secs < 1.5, '%.2f s %s' % (secs, got))
w20.close()

w21 = Wire(SLOW, 'big21.bas')
w21.init()
t21 = time.time()
try:
    w21.raw('x' * (1100 * 1024))
except OSError:
    pass   # the host may close while the tail is still being sent
got, secs = until_close(w21)
secs = time.time() - t21
errs = [m for m in got if m.get('event') == 'error']
check('round 2: a frame over 1 MB is reported as an error event, with text',
      len(errs) == 1 and '1048576' in (errs[0].get('text') or ''), str(got)[:200])
check('  and the socket closes at once', secs < 1.5, '%.2f s' % secs)
w21.close()

# AND WHILE THE PROGRAM RUNS (a third pass, 2026-10-08). The case above sends
# the frame before `launch`, where the session loop reads it. Sent while the
# program was running, the refusal was queued without waking the VM, so it was
# read only when the program ended: no event, the socket open for its whole
# run. The fixture runs about three seconds; "at once" is measured against that.
w24 = Wire(SLOW, 'big24.bas')
w24.init()
w24.send(seq=2, cmd='launch', stopAtEntry=False)
for _ in range(20):
    m24 = w24.recv(timeout=15)
    if m24 is None or m24.get('seq') == 2:
        break
time.sleep(0.3)
t24 = time.time()
try:
    w24.raw('x' * (1100 * 1024))
except OSError:
    pass
got, secs = until_close(w24)
secs = time.time() - t24
errs = [m for m in got if m.get('event') == 'error']
check('round 3: a frame over 1 MB sent while the program runs is reported too',
      len(errs) == 1 and '1048576' in (errs[0].get('text') or ''), str(got)[:200])
check('  and the socket closes at once, not when the program ends', secs < 1.5, '%.2f s' % secs)
w24.close()

# A FRAME SENT AFTER THE SESSION ENDED IS NOT ACTED ON (a fourth pass). The
# session ends with a half-close, so the host still READS -- and it used to act
# on what it read: a `disconnect terminate:true` sent after the detach killed
# the program the detach had let go to run to completion. The spec: false
# "detaches and lets it run to completion".
w25 = Wire(SLOW, 'late25.bas')
w25.init()
w25.send(seq=2, cmd='launch', stopAtEntry=False)
for _ in range(20):
    m25 = w25.recv(timeout=15)
    if m25 is None or m25.get('seq') == 2:
        break
w25.send(seq=3, cmd='disconnect', terminate=False)
until_close(w25)
try:
    w25.send(seq=4, cmd='disconnect', terminate=True)
except OSError:
    pass
try:
    out25, _ = w25.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w25.proc.kill()
    out25 = b''
check('round 4: a terminate sent after the detach does not kill the detached program',
      b'done' in out25, repr(out25[:40]))
w25.close()

w22 = Wire(SLOW, 'detach22.bas')
w22.init()
w22.send(seq=2, cmd='launch', stopAtEntry=True)
for _ in range(20):
    m = w22.recv(timeout=15)
    if m is None or m.get('event') == 'stopped':
        break
w22.send(seq=3, cmd='disconnect', terminate=False)
got, secs = until_close(w22)
check('round 2: a detach is answered ok and the socket closes at once',
      [m.get('ok') for m in got if m.get('seq') == 3] == [True] and secs < 1.5,
      '%.2f s %s' % (secs, got))
try:
    out22, _ = w22.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    w22.proc.kill()
    out22 = b''
check('  and the detached program still runs to its end', b'done' in out22, repr(out22[:40]))
w22.close()

RAW = ('rem a string that is not UTF-8\n'   # 1
       'b$ = bytestr$(255)\n'                 # 2
       'println "x"\n'                        # 3
       'end\n')                               # 4
w23 = Wire(RAW, 'raw23.bas')
w23.init()
w23.send(seq=2, cmd='setBreakpoints', path=w23.path, lines=[3])
w23.send(seq=3, cmd='launch', stopAtEntry=False)
for _ in range(20):
    m = w23.recv(timeout=15)
    if m is None or m.get('event') == 'stopped':
        break
w23.send(seq=4, cmd='variables', frame=0)
v23 = None
try:
    for _ in range(20):
        m = w23.recv(timeout=15)
        if m is None or m.get('seq') == 4:
            v23 = m
            break
    decoded = True
except UnicodeDecodeError:
    decoded = False
check('round 2: a variable holding byte 255 arrives in a frame that is valid UTF-8', decoded)
vals = [x.get('value') for x in (v23 or {}).get('variables', []) if x.get('name') == 'b$']
check('  and the byte reads as the four characters \\xFF', vals == ['\\xFF'], str(vals))
w23.send(seq=5, cmd='continue')
w23.close()


# ---------------------------------------------------------------------------
# 2026-10-09, round 2 of the adversarial loop: what a PEER'S BYTES can do to
# the host before a single field of them is read.
# ---------------------------------------------------------------------------
def exit_of(w, timeout=20):
    try:
        return w.proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        w.proc.kill()
        return None


def answers(got, s):
    return [m for m in got if m.get('seq') == s]


# C1. NESTING IS BOUNDED. fpjson's GetJSON is recursive descent and the tree
#     it returns is freed by a recursive destructor, so a frame of about 120 KB
#     of '[' killed the debuggee, and 800 KB crashed the host with an access
#     violation -- inside the 1 MB frame limit, so that limit was no defence.
#     The ceiling is 256, the number json_parse@ already refuses past
#     (MaxJsonDepth in PhosphorJsonLib), and the expected depths below are
#     COUNTED, not read off a run: an object is one level and every '[' inside
#     it one more. Round 2 counted on the TEXT, in front of the parser; since
#     round 3 the parser counts as it opens each container (C3 below says why).
DEEP = 300000   # '[' bytes: well past the crash, well inside the 1 MB frame limit
for label, frame in (
        ('pure nesting', '[' * DEEP),
        # The delimiter case: fpjson opens a string on ' as well as on ", so a
        # scan that knew only " is flipped INTO a string by the lone " inside a
        # single-quoted value, out again by the next key's opening quote, and
        # then reads every bracket after it as text. The scanner that guards
        # json_parse@ learned this the hard way (see JsonNestsTooDeep); kept
        # here now that no scan stands in front of this parser, as a case any
        # future one would have to get right.
        ('hidden behind a single-quoted "', '{"seq":2,"cmd":"x","a":\'"\',"b":' + '[' * DEEP)):
    wc1 = Wire(SLOW, 'deep_c1.bas')
    wc1.init()
    try:
        wc1.raw(frame + chr(10))
    except OSError:
        pass
    got, secs = until_close(wc1)
    errs = [m for m in got if m.get('event') == 'error']
    check('round 2 C1: a frame nested %d deep (%s) is refused with an error event naming 256'
          % (DEEP, label),
          len(errs) == 1 and '256' in (errs[0].get('text') or '')
          and not any('seq' in m for m in got), str(got)[:200])
    check('  and the host survives it (exit 0, not a crash)', exit_of(wc1) == 0)
    wc1.close()

# The boundary, both sides of it. 1 (the object) + 255 = 256 is allowed and is
# answered like any unknown command; 1 + 256 = 257 is not.
wc1b = Wire(SLOW, 'deep_c1b.bas')
wc1b.init()
wc1b.raw('{"seq":2,"cmd":"nosuch","x":' + '[' * 255 + ']' * 255 + '}' + chr(10))
r256 = None
for _ in range(10):
    m = wc1b.recv(timeout=15)
    if m is None or m.get('seq') == 2:
        r256 = m
        break
check('round 2 C1: nesting of exactly 256 is parsed and answered (unknown command)',
      r256 is not None and r256.get('ok') is False and 'nosuch' in (r256.get('error') or ''),
      str(r256))
wc1b.raw('{"seq":3,"cmd":"nosuch","x":' + '[' * 256 + ']' * 256 + '}' + chr(10))
got, secs = until_close(wc1b)
errs = [m for m in got if m.get('event') == 'error']
check('  and 257 is refused, with no answer under its seq',
      len(errs) == 1 and '256' in (errs[0].get('text') or '') and not answers(got, 3),
      str(got)[:200])
check('  and the host exits 0', exit_of(wc1b) == 0)
wc1b.close()

# Brackets inside a string are TEXT: a frame that is shallow and merely mentions
# brackets must not be refused. 300 of them in a value, depth 1.
wc1c = Wire(SLOW, 'deep_c1c.bas')
wc1c.init()
wc1c.raw('{"seq":2,"cmd":"nosuch","x":"' + '[' * 300 + '","y":\'' + '{' * 300 + '\'}' + chr(10))
r = None
for _ in range(10):
    m = wc1c.recv(timeout=15)
    if m is None or m.get('seq') == 2:
        r = m
        break
check('round 2 C1: brackets inside a string literal are not nesting',
      r is not None and r.get('ok') is False and 'nosuch' in (r.get('error') or ''), str(r))
wc1c.send(seq=3, cmd='disconnect', terminate=True)
until_close(wc1c)
wc1c.close()

# THE SECOND GetJSON. RefuseQueued answers frames the reader had already queued
# when the session ended -- and parsed each with the same unbounded call. The
# program sits inside ONE statement (pause) while both frames arrive, so they
# are both queued before the VM drains either: the disconnect is handled, and
# the deep frame behind it reaches RefuseQueued, deterministically.
PAUSE1 = ('rem one statement that takes a second, so frames queue behind it\n'   # 1
          'x = pause(1)\n'                                                      # 2
          'println "done"\n'                                                    # 3
          'end\n')                                                              # 4
wc1d = Wire(PAUSE1, 'deep_c1d.bas')
wc1d.init()
wc1d.send(seq=2, cmd='launch', stopAtEntry=False)
for _ in range(10):
    m = wc1d.recv(timeout=15)
    if m is None or m.get('seq') == 2:
        break
try:
    wc1d.raw('{"seq":3,"cmd":"disconnect","terminate":false}' + chr(10) + '[' * DEEP + chr(10))
except OSError:
    pass
got, secs = until_close(wc1d)
check('round 2 C1: a deep frame queued behind a disconnect does not kill the host',
      [m.get('ok') for m in answers(got, 3)] == [True], str(got)[:200])
try:
    outc1d, _ = wc1d.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    wc1d.proc.kill()
    outc1d = b''
check('  and the detached program runs to its end, exit 0',
      b'done' in outc1d and wc1d.proc.returncode == 0,
      'rc=%r out=%r' % (wc1d.proc.returncode, outc1d[:40]))
wc1d.close()

# C2. NO PEER BYTE SEQUENCE IS THE READER'S OWN SIGNAL. The reader queued #0
#     for "the socket closed" and #1 for "a frame was too long" into the SAME
#     inbox as the peer's lines, so a one-byte frame 0x00 was a silent detach
#     (and exit 2) and 0x01 a false "frame longer than 1048576". Each is one byte
#     that is not JSON, and the answer is the one every unparseable frame gets.
for byte in (0, 1):
    wc2 = Wire(SLOW, 'byte_c2_%d.bas' % byte)
    wc2.init()
    wc2.conn.sendall(bytes([byte, 10]))
    got, secs = until_close(wc2)
    errs = [m for m in got if m.get('event') == 'error']
    text = (errs[0].get('text') or '') if errs else ''
    check('round 2 C2: a one-byte frame 0x%02x is reported as a frame that does not parse'
          % byte,
          len(errs) == 1 and 'did not parse' in text and '1 bytes' in text
          and '1048576' not in text, str(got)[:200])
    check('  and the host exits 0, as for any unparseable frame', exit_of(wc2) == 0)
    wc2.close()

# C3. THE DEPTH IS COUNTED BY THE PARSER THAT RECURSES (round 3, 2026-10-09).
#     Round 2 bounded the nesting with a SCAN of the frame's text in front of
#     fpjson, and the scan and fpjson disagreed about where a string ends.
#     fpjson's scanner is line-oriented (jsonscanner.pp, FetchLine): a bare CR
#     ends its "line", a string literal runs on past that end to its closing
#     quote, and when the next token finds the terminating #0 it fetches the
#     next line -- from the byte after the CR, INSIDE the string it already
#     read. So in  ["<CR>,[[[...["  the brackets are string text to any
#     scanner that reads JSON, and real array-opens to fpjson the second time
#     through: the scan passed it, GetJSON recursed once per '[', and the host
#     died with an access violation (exit 0xC0000005, the editor saw a reset).
#     The depth is now counted by the parser itself, as it opens each array or
#     object, so there is no second reading to disagree with -- and the
#     expected answers below are derived from the frames as they were BUILT,
#     and from jsonscanner.pp read by hand, never off a run.
QUICK = ('rem ends at once when the session lets it go\n'   # 1
         'println "done"\n'                                 # 2
         'end\n')                                           # 3
REFUSALS = ('nests deeper than 256 levels', 'did not parse as JSON', 'not a JSON object')


def one_frame(payload, name):
    """One session, one payload of raw bytes (it carries its own LF), then a
    disconnect. Answers (what the host sent, its exit code)."""
    w = Wire(QUICK, name)
    w.init()
    try:
        w.conn.sendall(payload + b'{"seq":9,"cmd":"disconnect","terminate":true}\n')
    except OSError:
        pass
    got, secs = until_close(w)
    rc = exit_of(w)
    w.close()
    return got, rc


def said(got):
    """The host's one word on the frame: its error event's text, or 'answered'
    when seq 2 was answered as the unknown command it is, or '' for nothing."""
    errs = [m for m in got if m.get('event') == 'error']
    if errs:
        return errs[0].get('text') or ''
    if any(m.get('seq') == 2 and m.get('ok') is False and 'nosuch' in (m.get('error') or '')
           for m in got):
        return 'answered'
    return ''


# The finding's own frame, at both sizes it crashed at. The CR is the trigger:
# the same frame with a space for the CR is a string followed by nothing, and
# does not parse.
for n in (300000, 120000):
    got, rc = one_frame(b'["\r,' + b'[' * n + b'"\n', 'cr_c3_%d.bas' % n)
    check('round 3 C3: ["<CR>,  + %d x [ + "  is refused for its depth' % n,
          'nests deeper than 256 levels' in said(got), str(got)[:200])
    check('  and the host survives it (exit 0, not 0xC0000005)', rc == 0, 'rc=%r' % rc)
got, rc = one_frame(b'[" ,' + b'[' * 300000 + b'"\n', 'cr_c3_space.bas')
check('round 3 C3: the control -- a space for the CR -- is a string, and does not parse',
      'did not parse as JSON' in said(got) and rc == 0, '%r rc=%r' % (str(got)[:200], rc))

# A GENERATED SWEEP over the axes a reading can disagree on: what comes before
# the tower, how a string is opened, where a CR / CR LF / LF sits, the tower's
# shape, and what follows it. Two kinds of frame:
#
#   IN PLAIN SIGHT -- no CR, no LF, no string left open in front of the tower,
#   and a prefix fpjson reads without error (the table says which, from
#   jsonscanner.pp: a BOM is an invalid character to its string constructor,
#   which skips one only from a stream with joBOMCheck; '/' is one unless
#   joComments is set, and GetJSON sets neither). Its depth is the prefix's
#   plus the tower's, counted from how it was built, and the verdict is
#   exactly: past 256, the depth refusal; at or under it, not that.
#
#   HIDDEN -- every other combination. What fpjson makes of these is its own
#   business (several re-read bytes, as above); what is asserted is that the
#   host says one of its refusals or answers the request, and exits 0.
import random
rng = random.Random(20261009)
PREFIXES = (   # (bytes, depth fpjson has opened at its end, read without error)
    (b'', 0, True),
    (b'{"seq":2,"cmd":"nosuch","x":', 1, True),
    (b'[', 1, True),
    (b'[1,', 1, True),
    (b'{"a":[', 2, True),
    (b'["\\u005b",', 1, True),             # an escaped '[' is text
    (b"['\\'',", 1, True),                 # an escaped single quote, inside single quotes
    (b'["\\\\",', 1, True),                # an escaped backslash: the quote after it closes
    (b'\xef\xbb\xbf[', 0, False),          # a BOM
    (b'[/*c*/', 1, False),                 # a comment
)
TOWERS = ((b'[', 1), (b'{"k":', 1), (b'[{"k":', 2))
OPENERS = (b'"', b"'", b'"\\"', b"'\\'", b'"\\u0022', b"'\"", b'"\'', b'"x\\\\')
BREAKS = (b'\r', b'\r\r', b'\r ', b' \r', b'\\\r', b'\r\n', b'\n', b'\r,', b'\r\r,')
SUFFIXES = (b'', b'"', b"'", b'"]', b'xyz', b'\r', b'"\r[[[', b']', b'\r"')

plain_bad, hidden_bad, cases = [], [], 0
# In plain sight: every reachable prefix, every tower shape, at the boundary and
# one past it, and far past it.
for pre, pdepth, reachable in PREFIXES:
    for tower, tdepth in TOWERS:
        for want_depth in (256, 257, 150000):
            n = max(0, -(-(want_depth - pdepth) // tdepth))   # towers to reach it
            depth = pdepth + n * tdepth
            frame = pre + tower * n
            got, rc = one_frame(frame + b'\n', 'plain_c3.bas')
            cases += 1
            text = said(got)
            if reachable:
                want = depth > 256
                good = rc == 0 and (('nests deeper than 256 levels' in text) == want) and \
                    (text == 'answered' or any(r in text for r in REFUSALS))
            else:
                good = rc == 0 and 'did not parse as JSON' in text
            if not good:
                plain_bad.append('%r..%r x%d depth %d: rc=%r %r'
                                 % (pre, tower, n, depth, rc, text[:60]))
check('round 3 C3: in plain sight, a frame is refused for depth exactly when it '
      'nests past 256 (%d frames)' % cases, not plain_bad, '; '.join(plain_bad[:3]))

# Hidden: the shape that crashed needs the string CLOSED by the frame's last
# byte (so the next token meets the #0 and re-reads from the CR) and a ','
# after the CR (so the re-read brackets are elements, not a syntax error) --
# so half the frames close with the opener's own quote, and half the breaks
# carry the comma. The first run of this sweep drew neither often enough and
# passed on the build that crashed; a sweep that cannot fail measures nothing.
hcases, hdeep = 0, 0
for k in range(160):
    pre = rng.choice(PREFIXES)[0]
    opener = rng.choice(OPENERS)
    brk = rng.choice(BREAKS)
    if rng.random() < 0.5 and not brk.endswith(b','):
        brk += b','
    tower = rng.choice(TOWERS)[0]
    suffix = opener[:1] if rng.random() < 0.5 else rng.choice(SUFFIXES)
    n = rng.choice((300, 100000, 300000)) // len(tower)
    frame = pre + opener + brk + tower * n + suffix
    got, rc = one_frame(frame + b'\n', 'hidden_c3.bas')
    hcases += 1
    text = said(got)
    if 'nests deeper than 256 levels' in text:
        hdeep += 1
    if not (rc == 0 and (text == 'answered' or any(r in text for r in REFUSALS))):
        hidden_bad.append('%r+%r+%r+%r x%d+%r: rc=%r %r'
                          % (pre, opener, brk, tower, n, suffix, rc, text[:60]))
check('round 3 C3: no generated frame with a CR, LF, quote or escape in front of a '
      'tower kills the host (%d frames)' % hcases, not hidden_bad,
      '%d bad, first: %s' % (len(hidden_bad), '; '.join(hidden_bad[:2])))
check('  and the sweep reached a hidden tower (%d refused for depth)' % hdeep, hdeep > 0)

# AND THE SECOND PARSE: RefuseQueued, which answers what was queued behind a
# disconnect, read that frame with the same pair. Built as wc1d is above.
wc3 = Wire(PAUSE1, 'deep_c3q.bas')
wc3.init()
wc3.send(seq=2, cmd='launch', stopAtEntry=False)
for _ in range(10):
    m = wc3.recv(timeout=15)
    if m is None or m.get('seq') == 2:
        break
try:
    wc3.conn.sendall(b'{"seq":3,"cmd":"disconnect","terminate":false}\n'
                     + b'["\r,' + b'[' * 300000 + b'"\n')
except OSError:
    pass
got, secs = until_close(wc3)
check('round 3 C3: the CR frame queued behind a disconnect does not kill the host',
      [m.get('ok') for m in answers(got, 3)] == [True], str(got)[:200])
try:
    outc3, _ = wc3.proc.communicate(timeout=20)
except subprocess.TimeoutExpired:
    wc3.proc.kill()
    outc3 = b''
check('  and the detached program runs to its end, exit 0',
      b'done' in outc3 and wc3.proc.returncode == 0,
      'rc=%r out=%r' % (wc3.proc.returncode, outc3[:40]))
wc3.close()

print('')
print('PASS %d   FAIL %d' % (len(ok), len(bad)))
if bad:
    print('failed: ' + ', '.join(bad))
sys.exit(1 if bad else 0)
