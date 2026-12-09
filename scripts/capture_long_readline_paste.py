#!/usr/bin/env python3
"""Real PTY fixtures, including commands larger than the visible screen."""
import fcntl
import json
import os
import pathlib
import pty
import select
import signal
import struct
import sys
import tempfile
import termios
import time

PROMPT = b"SB_PROMPT> "

def capture(directory, width, height, count, wrapped=False, history=0):
    target = directory / "body.txt"
    target.unlink(missing_ok=True)
    rows = []
    for i in range(count):
        if i % 9 == 2:
            rows.append("")
        else:
            size = 17 + (i * 13) % 70
            if wrapped and i % 3 == 1:
                size = width + 15
            alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
            body = (alphabet * ((size + len(alphabet) - 1) // len(alphabet)))[:size]
            rows.append(f"SB_LINE_{i:03d}: " + body)
    script = (f"cat >> {target} <<'SB_HEREDOC'; "
              "printf '%s%s\\n' SB_RUN_ OK\n" +
              "\n".join(rows) + "\nSB_HEREDOC")
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(TERM="xterm-256color", PS1=PROMPT.decode(),
                          PS2="> ", PROMPT_COMMAND="", INPUTRC="/dev/null",
                          LC_ALL="C", HISTFILE="/dev/null")
        os.execv("/bin/bash", ["bash", "--noprofile", "--norc", "-i"])

    def send(data):
        while data:
            data = data[os.write(fd, data):]

    def read_until(marker):
        deadline = time.monotonic() + 15
        result = bytearray()
        while time.monotonic() < deadline:
            if select.select([fd], [], [], .25)[0]:
                data = os.read(fd, 65536)
                if not data:
                    raise RuntimeError("PTY closed")
                result.extend(data)
            elif marker in result:
                return bytes(result)
        raise RuntimeError(f"Timed out: {marker!r} {result[-200:]!r}")

    try:
        fcntl.ioctl(fd, termios.TIOCSWINSZ,
                    struct.pack("HHHH", height, width, 0, 0))
        initial = read_until(PROMPT)
        if history:
            send(f"printf 'SB_HISTORY\\n%.0s' {{1..{history}}}\r".encode())
            initial += read_until(PROMPT)
        assert b"\x1b[?2004h" in initial
        send(b"\x1b[200~" + script.encode() + b"\x1b[201~")
        pasted = read_until(b"SB_HEREDOC")
        assert not target.exists(), "Paste executed before Enter"
        send(b"\r")
        accepted = read_until(PROMPT)
        assert target.read_text() == "\n".join(rows) + "\n", "Command data damaged"
        assert b"SB_RUN_OK\r\n" in accepted
        return dict(width=width, height=height, script=script,
                    initial=initial.decode(), pasted=pasted.decode(),
                    accepted=accepted.decode(), rows=rows, history=history)
    finally:
        os.close(fd)
        try:
            os.kill(pid, signal.SIGHUP)
        except ProcessLookupError:
            pass
        os.waitpid(pid, 0)

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="sbpty-") as name:
        cases = [(136, 35, 40, False, 32),
                 (136, 35, 60, True, 40),
                 (100, 18, 35, False, 12),
                 (136, 35, 32, False, 31)]
        fixtures = [capture(pathlib.Path(name), *case) for case in cases]
    pathlib.Path(sys.argv[1]).write_text(json.dumps(fixtures), encoding="utf-8")
    print("Bash real over-height fixtures, exact-once command results:", len(fixtures))
