#!/usr/bin/env python3
"""F44 regression test: Ctrl-C in the interactive REPL.

Drives bin/sdata through a pseudo-terminal, because the integration suite's
.repl tests pipe stdin and so cannot deliver a real SIGINT.  Checks that

  * Ctrl-C at the idle prompt prints a hint and the prompt again (no exit);
  * Ctrl-C during a RUN that never ends cancels it ("Interrupted."), the data
    table is as it was, and the session carries on;
  * Ctrl-C while a SYSTEM command runs stops the command, not the session;
  * a SECOND Ctrl-C before the first has been acted on still exits (130), so
    code that never polls cannot trap the user;
  * QUIT still exits 0.

Skipped (exit 0) where the pty module is unavailable (Windows).

Run: python3 scripts/repl_interrupt_test.py [path/to/sdata]   (default ./bin/sdata)
"""

import os
import select
import signal
import sys
import time

try:
    import pty
except ImportError:
    print("repl_interrupt_test: SKIPPED (no pty module on this platform)")
    sys.exit(0)

SDATA = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "./bin/sdata")
CTRL_C = b"\x03"
PROMPT = b"sdata> "


class Session:
    def __init__(self):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:                      # child
            os.execv(SDATA, [SDATA])
        self.buf = b""

    def read_until(self, needle, timeout=10.0, start=0):
        """Read until `needle` appears at or after offset `start` of the
        transcript; return the offset just past it, or fail."""
        deadline = time.time() + timeout
        while True:
            i = self.buf.find(needle, start)
            if i >= 0:
                return i + len(needle)
            left = deadline - time.time()
            if left <= 0:
                fail("timed out waiting for %r; transcript so far:\n%s"
                     % (needle, self.buf.decode(errors="replace")))
            r, _, _ = select.select([self.fd], [], [], left)
            if r:
                try:
                    chunk = os.read(self.fd, 4096)
                except OSError:
                    chunk = b""
                if not chunk:
                    fail("session ended while waiting for %r; transcript:\n%s"
                         % (needle, self.buf.decode(errors="replace")))
                self.buf += chunk

    def send(self, data):
        os.write(self.fd, data)

    def wait_exit(self, timeout=10.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                return os.WEXITSTATUS(status) if os.WIFEXITED(status) else -os.WTERMSIG(status)
            try:                               # drain so the child never blocks on output
                r, _, _ = select.select([self.fd], [], [], 0.05)
                if r:
                    os.read(self.fd, 4096)
            except OSError:
                pass
        fail("session did not exit within %.0fs" % timeout)

    def alive(self):
        pid, _ = os.waitpid(self.pid, os.WNOHANG)
        return pid == 0

    def kill(self):
        try:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except OSError:
            pass


def fail(msg):
    print("repl_interrupt_test: FAILED: " + msg)
    sys.exit(1)


def check(cond, msg):
    if not cond:
        fail(msg)


def run():
    # --- 1. idle prompt: hint + prompt again, session survives -------------
    s = Session()
    try:
        pos = s.read_until(PROMPT)
        s.send(CTRL_C)
        pos = s.read_until(b"Use QUIT or Ctrl-D to exit.", start=pos)
        pos = s.read_until(PROMPT, start=pos)          # prompt redrawn
        check(s.alive(), "idle Ctrl-C ended the session")

        # --- 2. a RUN that never ends is cancelled; table is kept ----------
        s.send(b"REPEAT 3\nLET X = RECNO\nRUN\n")
        pos = s.read_until(b"RUN complete. 3 records", start=pos)
        pos = s.read_until(PROMPT, start=pos)
        s.send(b"LET I = 1\nWHILE I > 0\nLET Y = 1\nWEND\nRUN\n")
        time.sleep(1.0)                                # let it spin
        s.send(CTRL_C)
        pos = s.read_until(b"Interrupted.", start=pos, timeout=10)
        pos = s.read_until(PROMPT, start=pos)
        check(s.alive(), "Ctrl-C during RUN ended the session")
        s.send(b"DISPLAY X\n")
        pos = s.read_until(b"3.00000", start=pos)     # the 3 committed rows survive
        pos = s.read_until(PROMPT, start=pos)

        # --- 3. Ctrl-C during SYSTEM: the command dies, the session lives --
        s.send(b'SYSTEM "sleep 30"\n')
        time.sleep(0.7)
        s.send(CTRL_C)
        pos = s.read_until(PROMPT, start=pos, timeout=10)
        check(s.alive(), "Ctrl-C during SYSTEM ended the session")

        # --- 4. QUIT exits 0 -------------------------------------------------
        s.send(b"QUIT\n")
        code = s.wait_exit()
        check(code == 0, "QUIT exited with status %r, expected 0" % code)
    finally:
        s.kill()

    # --- 5. second Ctrl-C before the first is acted on exits (130) ----------
    # The shell ignores SIGINT, so SYSTEM runs on and nothing polls: the first
    # Ctrl-C can only be recorded, the second must end the session.
    s = Session()
    try:
        pos = s.read_until(PROMPT)
        s.send(b"SYSTEM \"trap '' INT; sleep 20\"\n")
        time.sleep(0.7)
        s.send(CTRL_C)
        time.sleep(0.3)
        s.send(CTRL_C)
        code = s.wait_exit(timeout=8)
        check(code == 130, "double Ctrl-C exited with status %r, expected 130" % code)
    finally:
        s.kill()


run()
print("repl_interrupt_test: OK")
