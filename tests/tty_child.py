"""Inert terminal reader for the disposable installer. Only synthetic input."""
import os
from pathlib import Path
import signal
import termios

assert Path("fixture/isolated").is_file()
mode = Path("fixture/mode").read_text()
fd = os.open("/dev/tty", os.O_RDWR)
assert os.tcgetpgrp(fd) == os.getpgrp()
assert all(os.isatty(i) and os.tcgetpgrp(i) == os.getpgrp() for i in range(3))
original = termios.tcgetattr(fd)
assert original[3] & termios.ECHO
hidden = original.copy()
hidden[3] &= ~termios.ECHO
signal.signal(signal.SIGINT, signal.SIG_DFL)
termios.tcsetattr(fd, termios.TCSANOW, hidden)
try:
    if mode == "failure":
        os._exit(23)  # Intentionally leave echo off to test recovery.
    print("Fixture ready", flush=True)
    assert os.read(fd, 128) == b"synthetic-marker\n"
finally:
    termios.tcsetattr(fd, termios.TCSANOW, original)
    os.close(fd)
