"""A server that hangs up in the middle of an upload must not end the program.

    python tests/http_hangup_test.py <phosphor>

On Unix, writing to a socket whose other end is gone raises SIGPIPE, and a signal
nobody asked about ends the process without a word: on macOS `phosphor run` died
this way on every large http_post$ to a server that closed early (exit by signal
13, nothing on either stream, 2026-12-28). What http_post$ promises is "" and an
a status of 0. Asked of the real binary: the package test host ignores the
signal for the sake of its own server, so it could never have seen this.
"""
import os
import socket
import struct
import subprocess
import sys
import tempfile
import threading


def serve(listener):
    while True:
        conn, _ = listener.accept()
        conn.recv(100)
        # RST, not FIN: the client's next write is the one that raises.
        conn.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0)
                        if os.name != 'nt' else struct.pack('hh', 1, 0))
        conn.close()


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    exe = os.path.abspath(sys.argv[1])
    listener = socket.socket()
    listener.bind(('127.0.0.1', 0))
    listener.listen(5)
    threading.Thread(target=serve, args=(listener,), daemon=True).start()
    program = '\n'.join([
        'b$ = "x"', 'for i = 1 to 25', '  b$ = b$ + b$', 'next',     # 32 MB
        'r$ = http_post$("http://127.0.0.1:%d/", b$)' % listener.getsockname()[1],
        'println "alive " + str$(len(r$)) + " " + str$(http_status("http://127.0.0.1:%d/"))' % listener.getsockname()[1], ''])
    fd, path = tempfile.mkstemp(suffix='.bas')
    try:
        os.write(fd, program.encode())
        os.close(fd)
        for turn in range(3):
            run = subprocess.run([exe, 'run', path], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60)
            said = run.stdout.replace(b'\r\n', b'\n')
            if run.returncode != 0 or said != b'alive 0 0\n':
                print('turn %d: exit %d, said %r, stderr %r'
                      % (turn + 1, run.returncode, said, run.stderr[:300]))
                return 1
    finally:
        os.remove(path)
    return 0


if __name__ == '__main__':
    sys.exit(main())
