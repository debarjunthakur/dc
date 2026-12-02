"""Run a shell snippet under a pseudo-terminal and answer its prompts.

usage: pty_run.py SHELL SNIPPET [ANSWER ...]
An ANSWER starting "raw:" is sent as it is, with backslash escapes (for keys and mouse reports).
With SNIPPET "-i" it starts an interactive shell and the ANSWERs are the lines typed into it.
Each ANSWER is sent (followed by Enter, unless it is Ctrl-C) once the shell has been
quiet for a moment, i.e. when it is waiting for input. Output is printed on exit.
"""
import os
import pty
import select
import sys
import time


def main():
    shell, snippet, answers = sys.argv[1], sys.argv[2], sys.argv[3:]
    pid, fd = pty.fork()
    if pid == 0:
        if snippet == "-i":
            extra = ["-f"] if shell.endswith("zsh") else ["--norc", "--noprofile"]
            os.execvp(shell, [shell, *extra, "-i"])
        os.execvp(shell, [shell, "-c", snippet])
    out = b""
    quiet_since = time.time()
    while True:
        ready, _, _ = select.select([fd], [], [], 0.1)
        if ready:
            try:
                data = os.read(fd, 4096)
            except OSError:
                break
            if not data:
                break
            out += data
            quiet_since = time.time()
        elif answers and time.time() - quiet_since > 0.4:
            answer = answers.pop(0)
            if answer.startswith("raw:"):
                data = answer[4:].encode("latin-1").decode("unicode_escape").encode("latin-1")
            else:
                data = answer.encode() if answer == "\x03" else (answer + "\n").encode()
            os.write(fd, data)
            quiet_since = time.time()
        elif not answers and time.time() - quiet_since > 5:
            os.kill(pid, 9)  # stuck waiting for input nobody will give
            break
    os.waitpid(pid, 0)
    sys.stdout.write(out.decode(errors="replace").replace("\r\n", "\n"))


main()
