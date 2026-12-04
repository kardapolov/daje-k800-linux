"""Rotate the K800 framebuffer and invert the same transform for touch."""
import array
import ctypes as C
import os
from pathlib import Path
import re
import subprocess

from PIL import Image, ImageGrab


WIDTH, HEIGHT = 1024, 600
ROTATE = (None, Image.Transpose.ROTATE_90, Image.Transpose.ROTATE_180, Image.Transpose.ROTATE_270)
AXIS = re.compile(r"x=\s*(-?\d+);y=\s*(-?\d+);z=\s*(-?\d+)")


def logical_point(turn, x, y):
    return ((x, y), (HEIGHT-1-y, x), (WIDTH-1-x, HEIGHT-1-y), (y, WIDTH-1-x))[turn]


def upright_axis(values):
    x, y, z = values
    axis, other, name = (x, y, "x") if abs(x) > abs(y) else (y, x, "y")
    if abs(axis) < 480 or abs(axis) < 1.35 * max(abs(other), abs(z)):
        return None
    return name + ("+" if axis > 0 else "-")


class Cursor(C.Structure):
    _fields_ = [("x", C.c_short), ("y", C.c_short), ("width", C.c_ushort),
                ("height", C.c_ushort), ("xhot", C.c_ushort), ("yhot", C.c_ushort),
                ("serial", C.c_ulong), ("pixels", C.POINTER(C.c_ulong))]


class Damage:
    """Track changes to the root window without copying an idle desktop."""
    def __init__(self, x11, display):
        self.display = display
        self.event = (C.c_long * 24)()
        self.check = x11.XCheckTypedEvent
        self.check.argtypes = [C.c_void_p, C.c_int, C.c_void_p]
        x11.XDefaultRootWindow.argtypes = [C.c_void_p]
        x11.XDefaultRootWindow.restype = C.c_ulong
        lib = C.CDLL("libXdamage.so.1")
        base, error = C.c_int(), C.c_int()
        args = [C.c_void_p, C.POINTER(C.c_int), C.POINTER(C.c_int)]
        lib.XDamageQueryExtension.argtypes = lib.XDamageQueryVersion.argtypes = args
        if not lib.XDamageQueryExtension(display, C.byref(base), C.byref(error)):
            raise RuntimeError("XDamage unavailable")
        self.event_type = base.value
        if not lib.XDamageQueryVersion(display, C.byref(base), C.byref(error)):
            raise RuntimeError("XDamage version unavailable")
        lib.XDamageCreate.argtypes = [C.c_void_p, C.c_ulong, C.c_int]
        lib.XDamageCreate.restype = C.c_ulong
        self.handle = lib.XDamageCreate(display, x11.XDefaultRootWindow(display), 3)
        self.subtract = lib.XDamageSubtract
        self.subtract.argtypes = [C.c_void_p, C.c_ulong, C.c_ulong, C.c_ulong]

    def changed(self):
        if not self.check(self.display, self.event_type, C.byref(self.event)):
            return False
        self.subtract(self.display, self.handle, 0, 0)
        return True


class RotatingScreen:
    def __init__(self, display, x11):
        self.display = display
        self.get_cursor = C.CDLL("libXfixes.so.3").XFixesGetCursorImage
        self.get_cursor.argtypes, self.get_cursor.restype = [C.c_void_p], C.POINTER(Cursor)
        self.free = x11.XFree
        self.free.argtypes = [C.c_void_p]
        self.cursor_serial = None
        self.previous_state = None
        try:
            self.damage = Damage(x11, display)
        except (OSError, RuntimeError):
            self.damage = None
        self.turn = 0
        self.candidate = None
        self.next_check = 0
        self.sensor = next((p / "axis_data" for p in Path("/sys/class/input").glob("input*")
                            if (p / "name").read_text().strip() == "mir3da"), None)
        self.axes = []
        calibration = Path("/opt/k800/orientation-axes")
        if calibration.exists():
            normal, clockwise = calibration.read_text().split()
            if normal in ("x+", "x-", "y+", "y-") and clockwise in ("x+", "x-", "y+", "y-") and normal[0] != clockwise[0]:
                opposite = {"+": "-", "-": "+"}
                self.axes = [normal, clockwise, normal[0]+opposite[normal[1]], clockwise[0]+opposite[clockwise[1]]]

    def update(self, now, touching):
        if not self.sensor or not self.axes or now < self.next_check:
            return
        self.next_check = now + 0.18
        try:
            sample = AXIS.fullmatch(self.sensor.read_text().strip())
        except OSError:
            sample = None
        axis = upright_axis(map(int, sample.groups())) if sample else None
        candidate = self.axes.index(axis) if axis else None
        if touching or candidate is None or candidate == self.turn:
            self.candidate = None
        elif self.candidate != candidate:
            self.candidate, self.since = candidate, now
        elif now - self.since >= 0.55:
            self.set_turn(candidate)
            self.candidate = None

    def set_turn(self, turn):
        if (self.turn ^ turn) & 1:
            mode = "K800-portrait" if turn & 1 else "1024x600"
            result = subprocess.run(["xrandr", "--output", "VNC-0", "--mode", mode])
            if result.returncode:
                return
        self.turn = turn
        print(f"Orientation {turn * 90} degrees clockwise", flush=True)

    def frame(self):
        ptr = self.get_cursor(self.display)
        cursor_position = None
        if ptr:
            try:
                cur = ptr.contents
                if cur.serial != self.cursor_serial:
                    pixels = array.array("I", (v & 0xffffffff for v in cur.pixels[:cur.width * cur.height])).tobytes()
                    self.cursor = Image.frombytes("RGBA", (cur.width, cur.height), pixels, "raw", "BGRA")
                    self.cursor_serial = cur.serial
                cursor_position = (cur.x - cur.xhot, cur.y - cur.yhot)
            finally:
                self.free(ptr)
        state = (self.turn, cursor_position, self.cursor_serial)
        if self.damage and not self.damage.changed() and state == self.previous_state:
            return None
        image = ImageGrab.grab(xdisplay=os.environ["DISPLAY"])
        expected = (HEIGHT, WIDTH) if self.turn & 1 else (WIDTH, HEIGHT)
        if image.size != expected:
            self.previous_state = None
            return None
        self.previous_state = state
        if cursor_position is not None:
            image.paste(self.cursor, cursor_position, self.cursor)
        if self.turn:
            image = image.transpose(ROTATE[self.turn])
        return image.tobytes("raw", "BGRX")
