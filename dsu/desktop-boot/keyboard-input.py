"""Forward the owner's paired BLE input devices to the K800 local Xvfb session."""
import ctypes as C
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import time

EVENT = struct.Struct("@llHHi")


def send_keys(fd):
    x11 = C.CDLL("libX11.so.6")
    xtst = C.CDLL("libXtst.so.6")
    x11.XOpenDisplay.argtypes = [C.c_char_p]
    x11.XOpenDisplay.restype = C.c_void_p
    xtst.XTestFakeKeyEvent.argtypes = [C.c_void_p, C.c_uint, C.c_int, C.c_ulong]
    x11.XFlush.argtypes = [C.c_void_p]
    x11.XCloseDisplay.argtypes = [C.c_void_p]
    display = x11.XOpenDisplay(b":57")
    if not display:
        return
    pressed = set()
    try:
        while packet := os.read(fd, EVENT.size * 32):
            for _, _, kind, code, value in EVENT.iter_unpack(packet):
                if kind != 1 or not 1 <= code <= 247 or value not in (0, 1):
                    continue
                xtst.XTestFakeKeyEvent(display, code + 8, value, 0)
                if value:
                    pressed.add(code)
                else:
                    pressed.discard(code)
            x11.XFlush(display)
    except OSError:
        pass
    finally:
        for code in pressed:
            xtst.XTestFakeKeyEvent(display, code + 8, 0, 0)
        x11.XFlush(display)
        x11.XCloseDisplay(display)


def send_mouse(fd):
    x11 = C.CDLL("libX11.so.6")
    xtst = C.CDLL("libXtst.so.6")
    x11.XOpenDisplay.argtypes = [C.c_char_p]
    x11.XOpenDisplay.restype = C.c_void_p
    x11.XFlush.argtypes = x11.XCloseDisplay.argtypes = [C.c_void_p]
    xtst.XTestFakeRelativeMotionEvent.argtypes = [C.c_void_p, C.c_int, C.c_int, C.c_ulong]
    button = xtst.XTestFakeButtonEvent
    button.argtypes = [C.c_void_p, C.c_uint, C.c_int, C.c_ulong]
    display = x11.XOpenDisplay(b":57")
    if not display:
        return
    buttons = {272: 1, 273: 3, 274: 2, 275: 8, 276: 9}
    held = set()
    dx = dy = 0

    def motion():
        nonlocal dx, dy
        if dx or dy:
            xtst.XTestFakeRelativeMotionEvent(display, dx, dy, 0)
            dx = dy = 0

    try:
        while packet := os.read(fd, EVENT.size * 32):
            for _, _, kind, code, value in EVENT.iter_unpack(packet):
                if kind == 2 and code == 0:
                    dx += value
                elif kind == 2 and code == 1:
                    dy += value
                elif kind == 1 and code in buttons and value in (0, 1):
                    motion()
                    number = buttons[code]
                    button(display, number, value, 0)
                    if value:
                        held.add(number)
                    else:
                        held.discard(number)
                elif kind == 2 and code in (6, 8):
                    motion()
                    wheel = (4 if value > 0 else 5) if code == 8 else (7 if value > 0 else 6)
                    for _ in range(abs(value)):
                        button(display, wheel, 1, 0)
                        button(display, wheel, 0, 0)
                elif kind == 0 and code == 0:
                    motion()
                    x11.XFlush(display)
    except OSError:
        pass
    finally:
        for number in held:
            button(display, number, 0, 0)
        x11.XFlush(display)
        x11.XCloseDisplay(display)


def input_number(address, kind):
    for event in Path("/sys/class/input").glob("event*"):
        try:
            dev = event / "device"
            if (dev / "id/bustype").read_text().strip() != "0005":
                continue
            if (dev / "uniq").read_text().strip().lower() != address:
                continue
            # The low word contains KEY_A and KEY_ENTER on both kernel word sizes.
            low = int((dev / "capabilities/key").read_text().split()[-1], 16)
            if kind == "mouse":
                rel = int((dev / "capabilities/rel").read_text().split()[-1], 16)
                matches = (rel & 3) == 3
            else:
                matches = low & (1 << 30) and low & (1 << 28)
            if matches:
                major, minor = map(int, (event / "dev").read_text().split(":"))
                return os.makedev(major, minor)
        except FileNotFoundError:
            continue
    return None


def monitor(kind):
    from gi.repository import Gio, GLib
    directory = Path("/run/k800-" + kind)
    directory.mkdir(mode=0o700, exist_ok=True)
    env = {"HOME": "/home/tablet", "XAUTHORITY": "/home/tablet/.Xauthority"}
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    children = {}
    while True:
        try:
            objects, = bus.call_sync("org.bluez", "/", "org.freedesktop.DBus.ObjectManager",
                                     "GetManagedObjects", None, None, Gio.DBusCallFlags.NONE, 3000, None).unpack()
        except GLib.Error:
            time.sleep(2)
            continue
        active = set()
        for interfaces in objects.values():
            device = interfaces.get("org.bluez.Device1", {})
            if not (device.get("Paired") and device.get("Connected")):
                continue
            number = input_number(device["Address"].lower(), kind)
            if number is None:
                continue
            active.add(number)
            if number in children and children[number].poll() is None:
                continue
            node = directory / str(number)
            node.unlink(missing_ok=True)
            os.mknod(node, stat.S_IFCHR | 0o600, number)
            try:
                with node.open("rb", buffering=0) as stream:
                    fd = stream.fileno()
                    children[number] = subprocess.Popen([sys.executable, "-I", __file__, kind, str(fd)], env=env,
                                                        pass_fds=(fd,), user=1000, group=1000, extra_groups=[])
            except OSError:
                pass
        for number in children.keys() - active:
            child = children.pop(number)
            if child.poll() is None:
                child.terminate()
            child.wait()
        time.sleep(1)


if __name__ == "__main__":
    kind = sys.argv[1] if len(sys.argv) > 1 else "keyboard"
    if len(sys.argv) == 2 and kind.isdecimal():
        send_keys(int(kind))
        sys.exit(0)
    if kind not in {"mouse", "keyboard"}:
        sys.exit(2)
    if len(sys.argv) == 3:
        (send_mouse if kind == "mouse" else send_keys)(int(sys.argv[2]))
    else:
        monitor(kind)
