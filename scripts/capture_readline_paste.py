#!/usr/bin/env python3
"""Capture actual Bash redisplay in an isolated 136x35 PTY."""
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
WIDTH, HEIGHT = 136, 35


def capture(directory, count):
    target = directory / "body.txt"
    target.unlink(missing_ok=True)
    rows = [f"SB_LINE_{i:02d}: " + "x" * (15 + (i * 13) % 95)
            for i in range(count)]
    # Append: duplicate execution would fail the file-content assertion.
    script = ("cat >> " + str(target) + " <<'SB_HEREDOC'; "
              "printf '%s%s\\n' SB_RUN_ OK\n" +
              "\n".join(rows) + "\nSB_HEREDOC")
    assert len(script.splitlines()[0]) + len(PROMPT) < WIDTH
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
        raise RuntimeError(f"Timed out waiting for {marker!r}: {result[-200:]!r}")

    try:
        fcntl.ioctl(fd, termios.TIOCSWINSZ,
                    struct.pack("HHHH", HEIGHT, WIDTH, 0, 0))
        initial = read_until(PROMPT)
        assert b"\x1b[?2004h" in initial
        send(b"\x1b[200~" + script.encode() + b"\x1b[201~")
        pasted = read_until(b"SB_HEREDOC")
        assert not target.exists(), "Paste executed before Enter"
        send(b"\r")
        accepted = read_until(PROMPT)
        assert target.read_text() == "\n".join(rows) + "\n", "PTY content differs"
        assert b"SB_RUN_OK\r\n" in accepted
        return dict(width=WIDTH, height=HEIGHT, script=script,
                    initial=initial.decode(), pasted=pasted.decode(),
                    accepted=accepted.decode(), rows=rows)
    finally:
        os.close(fd)
        try:
            os.kill(pid, signal.SIGHUP)
        except ProcessLookupError:
            pass
        os.waitpid(pid, 0)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="sbpty-") as name:
        # Keep the paste within the screen: over-height Readline redisplay
        # has a separate upstream bug in older Bash.
        fixtures = [capture(pathlib.Path(name), n) for n in (8, 29)]
    pathlib.Path(sys.argv[1]).write_text(json.dumps(fixtures), encoding="utf-8")
    print("Bash PTY heredoc contents and execution verified:", len(fixtures))
