"""Run disposable-home tests under a controlling macOS pseudo-terminal."""
import errno
import os
import pty
import re
import select
import signal
import termios
import time

PROMPT = re.compile(rb"\[y/N\] |Return to defer: |\(input hidden\) |Type UNINSTALL to move both folders: |Fixture ready|Waiting up to 45 minutes")


def terminal(cmd, home, env, answers="", *, redirect=None, background=False,
             detached=False, interrupt_wait=False, cancel=False):
    argv = list(map(str, cmd))
    pid, master = pty.fork()
    if pid == 0:
        try:
            os.chdir(home)
            if background or detached:
                # Leave the session leader as the foreground job.
                job = os.fork()
                if job:
                    os._exit(0 if os.waitpid(job, 0)[1] == 0 else 1)
                if detached:
                    os.setsid()
                else:
                    os.setpgid(0, 0)
            if redirect is not None:
                os.dup2(os.open(os.devnull, os.O_RDWR), redirect)
            os.execve(argv[0], argv, env)
        finally:
            os._exit(127)
    lines = iter(answers.splitlines())
    output = b""
    cursor = 0
    status = None
    deadline = time.monotonic() + 30
    try:
        while time.monotonic() < deadline:
            data = b""
            if select.select([master], [], [], .05)[0]:
                try:
                    data = os.read(master, 8192)
                except OSError as exc:
                    if exc.errno != errno.EIO:
                        raise
                    data = b""
                output += data
                for match in PROMPT.finditer(output, cursor):
                    cursor = match.end()
                    prompt = match.group()
                    if prompt.startswith(b"Waiting"):
                        if interrupt_wait:
                            os.kill(pid, signal.SIGINT)
                        continue
                    if prompt in (b"Fixture ready", b"(input hidden) "):
                        assert not termios.tcgetattr(master)[3] & termios.ECHO
                    if prompt == b"Fixture ready":
                        reply = b"\x03" if cancel else b"synthetic-marker\n"
                    else:
                        reply = (next(lines, "") + "\n").encode()
                    os.write(master, reply)
            if status is None:
                child, result = os.waitpid(pid, os.WNOHANG)
                if child:
                    status = result
            if status is not None and not data:
                break
        else:
            raise AssertionError("Terminal timed out: " + repr(output))
        assert termios.tcgetattr(master)[3] & termios.ECHO, "echo left disabled"
        return os.waitstatus_to_exitcode(status), output.decode().replace("\r\n", "\n")
    finally:
        if status is None:
            try:
                os.killpg(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            os.waitpid(pid, 0)
        os.close(master)
