#!/usr/bin/env python3
"""Checks the installed package on a computer with systemd that nobody uses. Needs root."""
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

sys.argv = sys.argv[:1]
import service_test as t  # noqa: E402

UNIT = "mouse-fixed.service"


def systemctl(*arguments):
    return subprocess.run(["systemctl", *arguments, UNIT], capture_output=True, text=True).stdout.strip()


def mice(user=0):
    """What a program of this user gets to know, or None if the service doesn't talk to it."""
    code = (
        "import socket, json; s = socket.socket(socket.AF_UNIX); s.settimeout(3); s.connect('/run/mouse-fixed/socket');"
        "s.sendall(b'{\"get\":true}\\n'); line = s.makefile().readline(); print(json.loads(line)['mice'] if line else None)")
    result = subprocess.run([sys.executable, "-c", code], user=user, capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else "None"


def wait_until(condition, seconds, text):
    end = time.monotonic() + seconds
    while not condition():
        assert time.monotonic() < end, text
        time.sleep(0.1)
    print("ok:", text)


def is_used():
    return mice() == "['Test mouse']"


assert (systemctl("is-enabled"), systemctl("is-active")) == ("enabled", "active")
fake = t.FakeMouse("Test mouse")
raw = t.opened("Test mouse")
wait_until(is_used, 5, "takes a mouse")

fake.send((t.REL, t.WHEEL, -1))
assert t.total(t.collect(t.opened("Mouse Fixed mouse"), 0.8), t.HI_RES) in range(-120, 0)
print("ok: scrolls")

session = pathlib.Path("/run/systemd/users/12345")
assert mice(12345) == "None"
session.parent.mkdir(exist_ok=True)
session.write_text("NAME=test\nSTATE=active\n")
assert mice(12345) == "['Test mouse']"
session.unlink()
print("ok: only listens to users who sit at the computer")

# The sandbox must leave enough to see for finding the desktop before the helper runs.
folder = tempfile.mkdtemp()
os.chmod(folder, 0o755)
shell = subprocess.Popen([shutil.copy("/bin/sleep", folder + "/gnome-shell"), "60"], user=12345)
session = pathlib.Path("/run/systemd/sessions/mouse-fixed-test")
session.parent.mkdir(exist_ok=True)
session.write_text("UID=12345\nACTIVE=1\nTYPE=wayland\nCLASS=user\n")
wait_until(lambda: "Desktop: GNOME wayland" in subprocess.run(
    ["journalctl", "-u", UNIT, "-o", "cat"], capture_output=True, text=True).stdout, 5, "finds the desktop")
session.unlink()
shell.kill()
shell.wait()
shutil.rmtree(folder)

pid = systemctl("show", "-P", "MainPID")
os.kill(int(pid), 19)
wait_until(lambda: systemctl("show", "-P", "MainPID") not in (pid, "0") and is_used(), 15, "starts again after it hung")

for _ in range(6):
    systemctl("kill", "-s", "SIGKILL")
    time.sleep(1.5)
assert systemctl("is-active") == "failed"
t.collect(raw, 0.05)
fake.send((t.REL, t.X, 9))
assert t.collect(raw, 0.1) == [(t.REL, t.X, 9)]
print("ok: the mouse works without it after too many crashes")
systemctl("reset-failed")
systemctl("start")
wait_until(is_used, 5, "can be started again")
fake.unplug()
