"""K800 read-only USB screen endpoint. Runs as the desktop user."""
import hashlib
import mmap
import os
import re
import struct
import time
import zlib

WIDTH, HEIGHT = 1024, 600
RAW_SIZE = WIDTH * HEIGHT * 4
REQUEST = re.compile(rb"GET (-|[0-9a-f]{64})\n")


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def encode_png(frame):
    # fb0 on this board is BGRX with a pitch of 4096 bytes.
    rgb = bytearray(WIDTH * HEIGHT * 3)
    rgb[0::3], rgb[1::3], rgb[2::3] = frame[2::4], frame[1::4], frame[0::4]
    stride = WIDTH * 3
    scanlines = b"".join(b"\0" + rgb[i:i + stride] for i in range(0, len(rgb), stride))
    header = struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", header)
            + png_chunk(b"IDAT", zlib.compress(scanlines, 2)) + png_chunk(b"IEND", b""))


def write_all(stream, data):
    view = memoryview(data)
    while view:
        count = stream.write(view)
        if not count:
            raise OSError("USB disconnected")
        view = view[count:]


def serve(stream, framebuffer):
    previous = None
    while True:
        request = stream.readline(70)
        if not request:
            return
        match = REQUEST.fullmatch(request)
        if not match:
            continue
        frame = framebuffer[:]
        if frame != previous:
            png = encode_png(frame)
            digest = hashlib.sha256(png).hexdigest().encode()
            previous = frame
        payload = b"" if match[1] == digest else png
        write_all(stream, b"K800PNG1 %d %s\n" % (len(payload), digest))
        write_all(stream, payload)


def main():
    import termios
    import tty

    with open("/run/k800-fb", "rb", buffering=0) as fb, mmap.mmap(fb.fileno(), RAW_SIZE, access=mmap.ACCESS_READ) as frame:
        while True:
            try:
                fd = os.open("/run/k800-screen", os.O_RDWR | os.O_NOCTTY)
                with os.fdopen(fd, "r+b", buffering=0) as port:
                    tty.setraw(port.fileno(), termios.TCSANOW)
                    serve(port, frame)
            except OSError:
                pass
            time.sleep(0.5)


if __name__ == "__main__":
    main()
