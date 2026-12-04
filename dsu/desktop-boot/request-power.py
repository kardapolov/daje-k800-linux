#!/usr/bin/python3
import fcntl
import os
from pathlib import Path
import sys
import time

action, = sys.argv[1:]
if action not in {"reboot", "poweroff", "android", "check"}:
    sys.exit(2)

locks = []
try:
    for name in ("lock-frontend", "lock"):
        fd = os.open("/var/lib/dpkg/" + name, os.O_RDWR | os.O_CLOEXEC)
        fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        locks.append(fd)
except BlockingIOError:
    sys.exit("A package installation is in progress. Try again when apt finishes.")
if action == "check":
    sys.exit(0)
os.setgroups([])
os.setgid(1000)
os.setuid(1000)
Path("/run/user/1000", action).touch()
# Keep new package transactions from starting while PID 1 handles the request.
time.sleep(8)
