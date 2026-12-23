#!/usr/bin/env python3
"""Uses the real service with mice that exist only in software. Needs root, /dev/uinput and no other mouse program.

Usage: service_test.py <path of mouse-fixed-service>
"""
import fcntl
import glob
import json
import os
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest

SERVICE = sys.argv.pop() if len(sys.argv) > 1 else "mouse-fixed-service"
KEY, REL, ABS = 1, 2, 3
X, Y, WHEEL, HI_RES = 0, 1, 8, 11
LEFT, MIDDLE, SIDE = 0x110, 0x112, 0x113
SLOT, TOUCH_ID = 0x2F, 0x39
EVENT = struct.Struct("llHHi")


class FakeMouse:
    def __init__(self, name):
        self.file = os.open("/dev/uinput", os.O_WRONLY)
        for request, code in [(100, KEY), (100, REL)] + [(101, b) for b in range(0x110, 0x118)] + [
            (102, r) for r in (X, Y, 6, WHEEL, HI_RES, 12)
        ]:
            fcntl.ioctl(self.file, 0x40045500 | request, code)
        fcntl.ioctl(self.file, 0x405C5503, struct.pack("HHHH80sI", 3, 1, 1, 1, name.encode(), 0))
        fcntl.ioctl(self.file, 0x5501)

    def send(self, *events):
        for kind, code, value in (*events, (0, 0, 0)):
            os.write(self.file, EVENT.pack(0, 0, kind, code, value))

    def unplug(self):
        if self.file is not None:
            os.close(self.file)
            self.file = None


def opened(name):
    """Opens the device with this name like a program on the desktop would."""
    for _ in range(100):
        for path in glob.glob("/sys/class/input/event*/device/name"):
            with open(path) as file:
                if file.read().strip() == name:
                    try:
                        return os.open("/dev/input/" + path.split("/")[4], os.O_RDONLY | os.O_NONBLOCK)
                    except OSError:
                        pass
        time.sleep(0.02)
    raise AssertionError("no device " + name)


def collect(file, seconds):
    events, end = [], time.monotonic() + seconds
    while (left := end - time.monotonic()) > 0:
        if select.select([file], [], [], left)[0]:
            data = os.read(file, EVENT.size * 64)
            events += [event[2:] for event in EVENT.iter_unpack(data) if event[2] != 0]
    return events


def total(events, code):
    return sum(value for kind, c, value in events if (kind, c) == (REL, code))


class ServiceTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.folder)
        self.fake = self.plug("Test mouse")
        self.raw = opened("Test mouse")
        self.start()
        self.wait_for_mice("Test mouse")

    def plug(self, name):
        fake = FakeMouse(name)
        self.addCleanup(fake.unplug)
        return fake

    def stop(self):
        self.service.kill()
        self.service.wait()

    def start(self):
        environment = {**os.environ, "RUNTIME_DIRECTORY": self.folder, "STATE_DIRECTORY": self.folder}
        self.service = subprocess.Popen([SERVICE], env=environment, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(self.stop)
        self.mouse = opened("Mouse Fixed mouse")
        self.pad = opened("Mouse Fixed touchpad")
        self.keyboard = opened("Mouse Fixed keyboard")

    def connect(self):
        client = socket.socket(socket.AF_UNIX)
        client.settimeout(3)
        for _ in range(100):
            try:
                client.connect(self.folder + "/socket")
                break
            except OSError:
                time.sleep(0.05)
        else:
            raise AssertionError("the service does not listen")
        file = client.makefile("rw")
        client.close()  # The file keeps the connection until it is closed too.
        self.addCleanup(file.close)
        return file

    def ask(self, client, **request):
        client.write(json.dumps(request) + "\n")
        client.flush()

    def wait_for_mice(self, *names):
        client = self.connect()
        for _ in range(100):
            self.ask(client, get=True)
            if json.loads(client.readline())["mice"] == sorted(names):
                return
            time.sleep(0.05)
        raise AssertionError("not used: " + str(names))

    def test_plain_use(self):
        self.fake.send((REL, X, 5), (REL, Y, -3))
        self.fake.send((KEY, LEFT, 1))
        self.fake.send((KEY, LEFT, 0))
        self.assertEqual(collect(self.mouse, 0.1), [(REL, X, 5), (REL, Y, -3), (KEY, LEFT, 1), (KEY, LEFT, 0)])
        self.assertEqual(collect(self.raw, 0.05), [], "programs must not see the real mouse as well")

    def test_scrolling_glides(self):
        self.fake.send((REL, WHEEL, -1), (REL, HI_RES, -120))
        events = collect(self.mouse, 0.8)
        self.assertEqual((total(events, HI_RES), total(events, WHEEL)), (-120, -1))
        self.assertGreater(len(events), 20)

    def test_drag_moves_three_fingers(self):
        helper = self.connect()
        self.ask(helper, desktop={"name": "GNOME", "session": "wayland"})
        time.sleep(0.05)
        self.fake.send((KEY, MIDDLE, 1))
        touches, moves = [], []
        for _ in range(100):
            self.fake.send((REL, X, 5))
            touches += collect(self.pad, 0.002)
            moves += collect(self.mouse, 0.0005)  # The kernel drops what waits for too long.
        self.fake.send((KEY, MIDDLE, 0))
        touches += collect(self.pad, 0.3)
        self.assertEqual(len([e for e in touches if e[:2] == (ABS, TOUCH_ID) and e[2] >= 0]), 3)
        self.assertEqual(touches.count((ABS, TOUCH_ID, -1)), 3)
        x = [value for kind, code, value in touches if (kind, code) == (ABS, X)]
        self.assertTrue(4000 < x[-1] - x[0] < 5800, x[-1] - x[0])
        moves += collect(self.mouse, 0.1)
        self.assertEqual([e for e in moves if e[0] == KEY], [])
        # GNOME makes it longer again, up to twice. Together it has to be the third of the screen that the fingers moved.
        self.assertTrue(300 < total(moves, X) < 480, total(moves, X))

        # Without the helper and a session nobody knows if the desktop has gestures, so keys do it.
        helper.close()
        time.sleep(0.1)
        self.fake.send((KEY, MIDDLE, 1))
        for _ in range(40):
            self.fake.send((REL, X, -5))
        self.fake.send((KEY, MIDDLE, 0))
        self.assertEqual([code for _, code, value in collect(self.keyboard, 0.2) if value], [29, 56, 106])
        self.assertEqual(collect(self.pad, 0.05), [])

    def test_a_drag_works_before_the_helper_runs(self):
        """Like right after the installation, when nobody has opened the window yet."""
        session = "/run/systemd/sessions/mouse-fixed-test"
        os.makedirs(os.path.dirname(session), exist_ok=True)
        self.addCleanup(os.unlink, session)
        with open(session, "w") as file:
            file.write("UID=1000\nACTIVE=1\nSTATE=active\nTYPE=wayland\nCLASS=user\n")
        # Debian 13 doesn't say which desktop it is, only the running programs do.
        program = shutil.copy("/bin/sleep", self.folder + "/gnome-shell")
        os.chmod(self.folder, 0o755)
        shell = subprocess.Popen([program, "60"], user=1000)
        self.addCleanup(shell.wait)
        self.addCleanup(shell.kill)
        time.sleep(2.2)
        self.fake.send((KEY, MIDDLE, 1))
        touches = []
        for _ in range(100):
            self.fake.send((REL, Y, -5))
            touches += collect(self.pad, 0.002)
        self.fake.send((KEY, MIDDLE, 0))
        touches += collect(self.pad, 0.3)
        self.assertEqual(touches.count((ABS, TOUCH_ID, -1)), 3)
        self.assertEqual(collect(self.keyboard, 0.05), [])

    def test_settings_are_used_and_kept(self):
        client = self.connect()
        self.ask(client, get=True)
        reply = json.loads(client.readline())
        self.assertEqual(reply["settings"], reply["defaults"])
        settings = reply["settings"]
        settings["scroll"]["reverseVertical"] = True
        settings["buttons"]["assignments"].append(
            {"trigger": {"button": 3, "press": "click"}, "action": {"openApp": {"path": "firefox.desktop"}}})
        self.ask(client, settings=settings, desktop={"name": "KDE", "session": "wayland"})
        time.sleep(0.05)
        self.fake.send((REL, WHEEL, -1))
        self.assertEqual(total(collect(self.mouse, 0.8), HI_RES), 120)
        self.fake.send((KEY, SIDE, 1))
        self.fake.send((KEY, SIDE, 0))
        self.assertEqual(json.loads(client.readline()), {"open": "firefox.desktop"})

        self.stop()
        self.start()
        client = self.connect()
        self.ask(client, get=True)
        self.assertEqual(json.loads(client.readline())["settings"], settings)

    def test_capture_and_nonsense(self):
        client = self.connect()
        client.write("nonsense\n")
        client.flush()
        self.assertIn("error", json.loads(client.readline()))
        self.ask(client, capture=True)
        time.sleep(0.05)
        self.fake.send((KEY, SIDE, 1))
        self.fake.send((KEY, SIDE, 0))
        self.assertEqual(json.loads(client.readline()), {"button": 3})
        self.assertEqual(collect(self.mouse, 0.05), [])

    def test_mice_come_and_go(self):
        self.fake.send((KEY, LEFT, 1))
        time.sleep(0.05)
        self.fake.unplug()
        self.assertEqual(collect(self.mouse, 0.2), [(KEY, LEFT, 1), (KEY, LEFT, 0)])
        second = self.plug("Second mouse")
        raw = opened("Second mouse")
        self.wait_for_mice("Second mouse")
        second.send((REL, X, 7))
        self.assertEqual(collect(self.mouse, 0.1), [(REL, X, 7)])
        # The most important one: when the service dies, the mouse works without it.
        self.service.send_signal(signal.SIGKILL)
        self.service.wait()
        second.send((REL, X, 9))
        self.assertEqual(collect(raw, 0.1), [(REL, X, 9)])

    def test_a_held_button_is_not_cut_off(self):
        self.stop()
        self.fake.send((KEY, LEFT, 1))
        self.start()
        time.sleep(1)
        self.fake.send((KEY, LEFT, 0))
        self.assertEqual(collect(self.raw, 0.1), [(KEY, LEFT, 1), (KEY, LEFT, 0)])
        self.wait_for_mice("Test mouse")

    def test_turned_off(self):
        client = self.connect()
        self.ask(client, get=True)
        settings = json.loads(client.readline())["settings"]
        self.fake.send((KEY, LEFT, 1))
        time.sleep(0.05)
        self.ask(client, settings={**settings, "isEnabled": False})
        self.wait_for_mice()
        self.assertEqual(collect(self.mouse, 0.05), [(KEY, LEFT, 1), (KEY, LEFT, 0)])
        self.fake.send((KEY, LEFT, 0), (REL, X, 5))
        self.assertIn((REL, X, 5), collect(self.raw, 0.05))
        self.ask(client, settings=settings)
        self.wait_for_mice("Test mouse")

    def test_extreme_settings(self):
        client = self.connect()
        self.ask(client, get=True)
        settings = json.loads(client.readline())["settings"]
        settings["scroll"]["speed"] = 1e300
        self.ask(client, settings=settings)
        time.sleep(0.05)
        self.fake.send((REL, WHEEL, -1))
        self.assertEqual(total(collect(self.mouse, 1), WHEEL), -10)

    def test_idle_costs_nothing(self):
        def used():
            with open(f"/proc/{self.service.pid}/stat") as file:
                return sum(map(int, file.read().rsplit(")", 1)[1].split()[11:13]))

        before = used()
        time.sleep(2)
        self.assertLessEqual(used() - before, 1)


if __name__ == "__main__":
    unittest.main()
