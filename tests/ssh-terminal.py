"""Run inside a paired Debian desktop. No forced PTY flags or shell aliases."""
import os
import pty
import select
import signal
import time
from pathlib import Path


def terminal(args):
    pid, fd = pty.fork()
    if not pid:
        os.execvp("ssh", ["ssh", *args])

    def expect(token):
        data = b""
        end = time.monotonic() + 15
        while token not in data:
            if not select.select([fd], [], [], max(0, end - time.monotonic()))[0]:
                raise TimeoutError(args)
            data += os.read(fd, 4096)
        data.decode("utf-8")

    try:
        expect(b"PS C:\\CIDWork\\code>")
        os.write(fd, "'中文AC'\x1b[D\x1b[DB\r".encode())
        expect("中文ABC\r\n".encode())
        os.write(fd, b"\x1b[A\r")
        expect("中文ABC\r\n".encode())
        os.write(fd, b"exit\r")
        print("PASS", args[-1])
    finally:
        os.close(fd)
        if not os.waitpid(pid, os.WNOHANG)[0]:
            os.kill(pid, signal.SIGHUP)
            os.waitpid(pid, 0)


guide = Path.home() / "Desktop/Windows SSH 使用说明.txt"
guide_text = guide.read_text(encoding="utf-8")
assert "ssh host-windows" in guide_text and "hostrun --check" in guide_text
assert "CǐD" not in guide_text and "CIDWork" not in guide_text
terminal(["-F", "/etc/cid/ssh_config", "cid-windows"])
terminal(["host-windows"])
