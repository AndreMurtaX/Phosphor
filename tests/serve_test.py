#!/usr/bin/env python3
"""`phosphor serve`: a real server, asked over real sockets.

Usage: serve_test.py <phosphor binary>
"""
import http.client
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time

EXE = os.path.abspath(sys.argv[1])
WORK = tempfile.mkdtemp(prefix='phosphor-serve-')
ok, bad = 0, 0


def check(name, cond, detail=''):
    global ok, bad
    if cond:
        ok += 1
    else:
        bad += 1
        print('FAIL  %s   %s' % (name, detail))


def write(name, data):
    path = os.path.join(WORK, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(data if isinstance(data, bytes) else data.encode('utf-8'))
    return path


class Server(object):
    def __init__(self, *args, cwd=None):
        self.proc = subprocess.Popen([EXE, 'serve', '--port', '0'] + list(args), cwd=cwd,
                                     stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE)
        self.log = []
        self.port = None
        self.ready = threading.Event()
        threading.Thread(target=self.read, daemon=True).start()
        self.ready.wait(30)

    def read(self):
        for raw in self.proc.stderr:
            line = raw.decode('utf-8', 'replace').rstrip()
            self.log.append(line)
            m = re.search(r'http://[0-9.]+:([0-9]+)/', line)
            if m and self.port is None:
                self.port = int(m.group(1))
                self.ready.set()
        self.ready.set()

    def ask(self, method, target, body=None, headers=None):
        c = http.client.HTTPConnection('127.0.0.1', self.port, timeout=30)
        c.request(method, target, body, headers or {})
        r = c.getresponse()
        data = r.read()
        c.close()
        return r, data

    def raw(self, data, end=True):
        s = socket.create_connection(('127.0.0.1', self.port), timeout=30)
        s.sendall(data)
        if end:
            s.shutdown(socket.SHUT_WR)
        got = b''
        try:
            while True:
                part = s.recv(65536)
                if not part:
                    break
                got += part
        except ConnectionError:
            pass
        s.close()
        return got

    def close(self):
        self.proc.kill()
        self.proc.communicate()


write('app/lib/page.bas', 'function title$(s$)\n  return "<h1>" + s$ + "</h1>"\nendfunction\n')
write('app/data.txt', 'the data')
write('app/public/logo.png', bytes(range(256)))
write('secret.txt', 'SECRET')
APP = write('app/app.bas', r'''include "lib/page.bas"
hits = hits + 1
p$ = web_path$()
if p$ = "/" then
  println title$("Olá")
elseif p$ = "/echo" then
  a = web_setheader("Content-Type", "text/plain")
  print web_method$() + "|" + web_query$("q") + "|" + web_query$() + "|"
  print web_form$("name") + "|" + web_header$("X-Test") + "|" + web_cookie$("sid")
  print "|" + web_remote$() + "|" + str$(len(web_body$()))
elseif p$ = "/body" then
  print web_body$()
elseif p$ = "/hits" then
  print hits
elseif p$ = "/data" then
  print file_readalltext$("data.txt")
elseif p$ = "/secret" then
  print file_readalltext$("../secret.txt")
elseif p$ = "/secretfile" then
  print web_file("../secret.txt")
elseif p$ = "/logo" then
  a = web_file("public/logo.png")
elseif p$ = "/go" then
  a = web_redirect("/hits")
elseif p$ = "/cookies" then
  a = web_setheader("Set-Cookie", "a=1") : a = web_setheader("Set-Cookie", "b=2")
elseif p$ = "/inject" then
  a = web_setheader("X-A", "1\r\nX-B: 2")
elseif p$ = "/fail" then
  print "half a page"
  x = 1 / 0
elseif p$ = "/loop" then
  while 1 = 1
  endwhile
elseif p$ = "/input" then
  input x$
  print "[" + x$ + "]"
elseif p$ = "/big" then
  print string$(3000000, 120)
elseif p$ = "/end" then
  print "before"
  end
else
  a = web_status(404)
  print "no " + p$
endif
''')

s = Server('--timeout', '1500', APP, cwd=tempfile.gettempdir())
try:
    check('it says where it listens', s.port and 'http://127.0.0.1:' in s.log[0], str(s.log))
    r, b = s.ask('GET', '/')
    check('a page', r.status == 200 and b.decode('utf-8') == '<h1>Olá</h1>\n' and
          r.getheader('Content-Type') == 'text/html; charset=utf-8', repr((r.status, b)))
    r, b = s.ask('POST', '/echo?q=a%20b%2Bc+d&z=1', 'name=Jos%C3%A9+A%26B&x=2',
                 {'Content-Type': 'application/x-www-form-urlencoded', 'x-test': 'hi',
                  'Cookie': 'other=1; sid=abc=='})
    check('everything a request has', b.decode('utf-8') ==
          'POST|a b+c d|q=a%20b%2Bc+d&z=1|José A&B|hi|abc==|127.0.0.1|24', repr(b))
    blob = bytes(range(256)) * 8000
    r, b = s.ask('POST', '/body', blob)
    check('a 2 MB binary body comes back whole', b == blob, str(len(b)))
    a, b = s.ask('GET', '/hits')[1], s.ask('GET', '/hits')[1]
    check('a request starts from nothing', (a, b) == (b'1', b'1'), repr((a, b)))
    check('a relative path is the sandbox\'s', s.ask('GET', '/data')[1] == b'the data')
    r, b = s.ask('GET', '/secret')
    check('outside it nothing is read', b'SECRET' not in b, repr(b))
    r, b = s.ask('GET', '/secretfile')
    check('nor sent', b == b'-1', repr(b))
    r, b = s.ask('GET', '/logo')
    check('a file, byte for byte, with its type', b == bytes(range(256)) and
          r.getheader('Content-Type') == 'image/png', repr((r.getheader('Content-Type'), len(b))))
    r, b = s.ask('GET', '/go')
    check('a redirect', r.status == 303 and r.getheader('Location') == '/hits')
    r, b = s.ask('GET', '/cookies')
    check('two cookies', r.msg.get_all('Set-Cookie') == ['a=1', 'b=2'], str(r.msg))
    r, b = s.ask('GET', '/inject')
    check('a header cannot smuggle another', r.status == 500 and r.getheader('X-B') is None, str(r.msg))
    r, b = s.ask('GET', '/fail')
    check('a failure is a 500 that says nothing of why', r.status == 500 and
          b == b'500 Internal Server Error\n', repr(b))
    check('  and the log says why, by file and line',
          any('app.bas:' in l and 'division by zero' in l for l in s.log), str(s.log[-3:]))
    t = time.time()
    r, b = s.ask('GET', '/loop')
    check('an endless program is stopped', r.status == 500 and time.time() - t < 10)
    check('INPUT does not wait for anybody', s.ask('GET', '/input')[1] == b'? []')
    check('a 3 MB page', len(s.ask('GET', '/big')[1]) == 3000000)
    check('END ends the request, not the server', s.ask('GET', '/end')[1] == b'before')
    r, b = s.ask('GET', '/n%C3%A3o')
    check('404 with a decoded path', r.status == 404 and b.decode('utf-8') == 'no /não', repr(b))
    r, b = s.ask('HEAD', '/')
    check('HEAD has the length and no body', b == b'' and r.getheader('Content-Length') == '14',
          str(r.msg))

    def status(data, **kw):
        got = s.raw(data, **kw)
        return got.split(b' ')[1] if got.startswith(b'HTTP/1.1 ') else got[:40]
    H = b'Host: x\r\n'
    for name, data, want in [
        ('no Host', b'GET / HTTP/1.1\r\n\r\n', b'400'),
        ('HTTP/1.0 needs none', b'GET / HTTP/1.0\r\n\r\n', b'200'),
        ('two Hosts', b'GET / HTTP/1.1\r\n' + H + H + b'\r\n', b'400'),
        ('a climbing path', b'GET /a/../../secret.txt HTTP/1.1\r\n' + H + b'\r\n', b'400'),
        ('the same, encoded', b'GET /%2e%2e/secret.txt HTTP/1.1\r\n' + H + b'\r\n', b'400'),
        ('a backslash', b'GET /..%5csecret.txt HTTP/1.1\r\n' + H + b'\r\n', b'400'),
        ('a NUL', b'GET /a%00 HTTP/1.1\r\n' + H + b'\r\n', b'400'),
        ('a space before the colon', b'GET / HTTP/1.1\r\n' + H + b'A : b\r\n\r\n', b'400'),
        ('a folded header', b'GET / HTTP/1.1\r\n' + H + b' more: x\r\n\r\n', b'400'),
        ('two lengths', b'POST / HTTP/1.1\r\n' + H + b'Content-Length: 1\r\nContent-Length: 2\r\n\r\nab', b'400'),
        ('a signed length', b'POST / HTTP/1.1\r\n' + H + b'Content-Length: +1\r\n\r\na', b'400'),
        ('chunked', b'POST / HTTP/1.1\r\n' + H + b'Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n', b'501'),
        ('too long a body', b'POST / HTTP/1.1\r\n' + H + b'Content-Length: 99999999\r\n\r\n', b'413'),
        ('a length no integer holds', b'POST / HTTP/1.1\r\n' + H + b'Content-Length: 99999999999999999999\r\n\r\n', b'413'),
        ('too long a head', b'GET / HTTP/1.1\r\n' + H + b'A: ' + b'x' * 70000 + b'\r\n\r\n', b'431'),
        ('a body cut short', b'POST / HTTP/1.1\r\n' + H + b'Content-Length: 10\r\n\r\nabc', b'408'),
        ('another protocol', b'\x16\x03\x01\x02\x00\x01\x00\n\n', b'400'),
        ('a newer version', b'GET / HTTP/3.0\r\n' + H + b'\r\n', b'505'),
        ('bare line feeds', b'GET / HTTP/1.1\nHost: x\n\n', b'200'),
    ]:
        got = status(data)
        check('raw: ' + name, got == want, '%r, wanted %r' % (got, want))
    got = s.raw(b'POST /body HTTP/1.1\r\n' + H + b'Expect: 100-continue\r\nContent-Length: 0\r\n\r\n')
    check('raw: nothing to continue', got.startswith(b'HTTP/1.1 200'), repr(got[:60]))

    # A client that says nothing holds a connection, and only that.
    idle = [socket.create_connection(('127.0.0.1', s.port)) for _ in range(10)]
    for c in idle:
        c.sendall(b'GET / HT')
    t = time.time()
    check('slow clients delay only themselves', s.ask('GET', '/hits')[1] == b'1' and
          time.time() - t < 3, '%.1f s' % (time.time() - t))
    for c in idle:
        c.close()

    # Clients that leave before the answer: on Unix the write raises SIGPIPE.
    for _ in range(5):
        c = socket.create_connection(('127.0.0.1', s.port))
        c.sendall(b'GET /big HTTP/1.1\r\n' + H + b'\r\n')
        c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b'\x01\x00\x00\x00' +
                     (b'' if os.name == 'nt' else b'\x00\x00\x00\x00'))
        c.close()
    check('clients that leave do not take the server along', s.ask('GET', '/hits')[1] == b'1')

    answers = []
    threads = [threading.Thread(target=lambda: answers.append(s.ask('GET', '/hits')[1]))
               for _ in range(40)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(60)
    check('40 at once are all answered', answers == [b'1'] * 40, str(len(answers)))

    write('app/app.bas', 'print "edited"')
    check('an edited program answers the next request', s.ask('GET', '/')[1] == b'edited')
    write('app/app.bas', 'print (')
    check('one broken while serving is a 500, and the server lives',
          s.ask('GET', '/')[0].status == 500)
    check('nothing went to stdout, and it is still running', s.proc.poll() is None)
finally:
    s.close()

# --- the command line ---------------------------------------------------------------


def refused(*args):
    p = subprocess.run([EXE, 'serve'] + list(args), stdin=subprocess.DEVNULL,
                       capture_output=True, timeout=30)
    return p.returncode, p.stderr.decode('utf-8', 'replace')


GOOD = write('app/app.bas', 'print "x"')
for name, args, want in [
    ('no file', (), 'which file'),
    ('a missing file', ('nope.bas',), 'not found'),
    ('a bad port', ('--port', '70000', GOOD), '--port'),
    ('a host that is no address', ('--host', '127.0.0.x', GOOD), '--host'),
    ('a sandbox and none', ('--sandbox', WORK, '--no-sandbox', GOOD), 'contradict'),
    ('an unknown option', ('--prot', '1', GOOD), 'unknown'),
]:
    rc, err = refused(*args)
    check('refused: ' + name, rc == 2 and want in err, repr((rc, err)))
rc, err = refused(write('app/broken.bas', 'print 1\nprint (\n'))
check('a program that does not compile never starts serving',
      rc == 1 and re.search(r'broken\.bas:[23]: ', err), repr((rc, err)))

busy = socket.socket()
busy.bind(('127.0.0.1', 0))
busy.listen(1)
rc, err = refused('--port', str(busy.getsockname()[1]), GOOD)
check('a port in use is said', rc == 2 and 'cannot listen' in err, repr((rc, err)))
busy.close()

# --- bytecode, and no sandbox ----------------------------------------------------------
peek = write('app/peek.bas', 'print file_readalltext$("../secret.txt")')
pbc = os.path.join(WORK, 'app', 'peek.pbc')
subprocess.run([EXE, 'compile', peek, pbc], stdin=subprocess.DEVNULL, check=True, timeout=30)
s = Server('--no-sandbox', pbc, cwd=os.path.join(WORK, 'app'))
try:
    r, b = s.ask('GET', '/')
    check('--no-sandbox, from a .pbc', b == b'SECRET', repr((b, s.log)))
finally:
    s.close()

print('PASS %d   FAIL %d' % (ok, bad))
sys.exit(1 if bad else 0)
