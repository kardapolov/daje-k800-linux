"""Display the local Xvfb screen on K800 fb0 and send direct touches to X11."""
import ctypes as C
import fcntl
import mmap
import os
import select
import struct
import time
from pathlib import Path


def xfunction(library, name, returns, *args):
    func = getattr(library, name)
    func.restype, func.argtypes = returns, args
    return func


def main():
    x11 = C.CDLL("libX11.so.6")
    xtst = C.CDLL("libXtst.so.6")
    display = xfunction(x11, "XOpenDisplay", C.c_void_p, C.c_char_p)(None)
    if not display:
        raise RuntimeError("Cannot connect to local X server")
    d, i, delay = C.c_void_p, C.c_int, C.c_ulong
    move = xfunction(xtst, "XTestFakeMotionEvent", i, d, i, i, i, delay)
    button = xfunction(xtst, "XTestFakeButtonEvent", i, d, C.c_uint, i, delay)
    flush = xfunction(x11, "XFlush", i, d)

    src_fd = os.open("/run/user/1000/frames/Xvfb_screen0", os.O_RDONLY)
    screen = mmap.mmap(src_fd, 0, access=mmap.ACCESS_READ)
    h = struct.unpack_from(">25I", screen)
    width, height, pitch = h[4], h[5], h[12]
    start = h[0] + h[19] * 12
    if (h[1:6], h[7], h[11], h[14:17]) != ((7, 2, 24, 1024, 600), 0, 32, (0xff0000, 0xff00, 0xff)):
        raise ValueError(f"Unrecognized XWD header {h}")
    fb_fd = os.open("/run/k800-fb", os.O_RDWR)
    v = struct.unpack_from("=18I", fcntl.ioctl(fb_fd, 0x4600, bytes(160)))
    stride = int(Path("/sys/class/graphics/fb0/stride").read_text())
    if (v[:2], v[4:7], v[8:17], stride) != ((width, height), (0, 0, 32), (16,8,0,8,8,0,0,8,0), pitch):
        raise ValueError(f"Unsupported screen geometry or color order {v}, {stride}")
    size = stride * height
    if start + size > len(screen):
        raise ValueError("Incomplete X screen")
    fb = mmap.mmap(fb_fd, size, access=mmap.ACCESS_WRITE)
    touch = os.open("/run/k800-gsl", os.O_RDONLY | os.O_NONBLOCK)
    event = struct.Struct("=qqHHi")
    axes = []
    for code in (53, 54):
        _, low, high, *_ = struct.unpack("=6i", fcntl.ioctl(touch, 0x80184540 + code, bytes(24)))
        if high <= low:
            raise ValueError("Invalid touchscreen range")
        axes.append((low, high))
    opaque = bytes([255]) * (width * height)
    last_frame = None
    next_frame = 0
    fast_until = time.monotonic() + 2
    pos = [0, 0]
    previous_pos = None
    down = sent = False
    print(f"Local X11 on fb0, {width}x{height}, touch {axes}", flush=True)
    while True:
        now = time.monotonic()
        if now >= next_frame:
            frame = screen[start:start + size]
            if frame != last_frame:
                dst = bytearray(frame)
                dst[3::4] = opaque
                fb[:] = dst
                if last_frame is None:
                    Path("/run/user/1000/desktop-visible").touch()
                last_frame = frame
                fast_until = now + 0.35
            next_frame = now + (1/24 if now < fast_until else 0.18)
        if not select.select([touch], [], [], max(0, next_frame - time.monotonic()))[0]:
            continue
        for _, _, kind, code, value in event.iter_unpack(os.read(touch, event.size * 128)):
            if kind == 3 and code in (53, 54):
                axis = code - 53
                low, high = axes[axis]
                edge = (width, height)[axis] - 1
                pos[axis] = max(0, min(edge, (value-low) * edge // (high-low)))
            elif kind == 1 and code == 330:
                down = bool(value)
            elif kind == 0 and code == 0:
                if down and pos != previous_pos:
                    move(display, -1, *pos, 0)
                    previous_pos = pos.copy()
                if down != sent:
                    button(display, 1, int(down), 0)
                    sent = down
                flush(display)
                fast_until = time.monotonic() + 0.5
                next_frame = min(next_frame, time.monotonic() + 0.015)


if __name__ == "__main__":
    main()
