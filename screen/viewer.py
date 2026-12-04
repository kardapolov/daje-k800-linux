"""K800 USB screen viewer for Windows. --snapshot FILE also works while the GUI is open."""
import argparse
import base64
import contextlib
import hashlib
import io
import json
import mmap
import queue
import re
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from types import SimpleNamespace

import serial
from serial.tools import list_ports
from PIL import Image, ImageTk
import tkinter as tk
from tkinter import filedialog, messagebox, ttk


LIMIT = 2 * 1024 * 1024
SIZE = (1024, 600)
HEADER = re.compile(rb"K800PNG1 (\d{1,7}) ([0-9a-f]{64})\n")
SHARED = struct.Struct("<IdI32s")  # generation, heartbeat, length, SHA-256


@contextlib.contextmanager
def connect():
    matches = [p for p in list_ports.comports() if (p.vid, p.pid) == (0x1D6B, 0x0104)
               and (p.serial_number or "").upper() == "K800-SCREEN1"]
    if len(matches) == 1:
        with serial.Serial(matches[0].device, 115200, timeout=1.5, write_timeout=2) as port:
            port.reset_input_buffer()
            yield port
        return
    with ssh_screen() as port:
        yield port


@contextlib.contextmanager
def ssh_screen():
    # Use the same host-key verification and USB adapter selection as interactive SSH.
    helper = (Path(sys._MEIPASS) if getattr(sys, 'frozen', False)
              else Path(__file__).resolve().parents[1]) / 'Connect-K800.ps1'
    remote = """import mmap, sys
from types import SimpleNamespace
sys.path.insert(0, '/opt/k800')
from screen_device import serve, RAW_SIZE
with open('/run/k800-fb', 'rb') as fb, mmap.mmap(fb.fileno(), RAW_SIZE, access=mmap.ACCESS_READ) as frame:
    serve(SimpleNamespace(readline=sys.stdin.buffer.readline, write=sys.stdout.buffer.write), frame)
"""
    encoded = base64.b64encode(remote.encode()).decode('ascii')
    with tempfile.TemporaryDirectory() as tmp:
        probe = subprocess.run(
            ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', str(helper),
             '-ViewerHostFile', str(Path(tmp) / 'known_hosts')], capture_output=True,
            creationflags=subprocess.CREATE_NO_WINDOW)
        if probe.returncode:
            raise OSError("Ожидание K800 по USB")
        run_server = f'''python3 -u -c "import base64;exec(base64.b64decode('{encoded}'))"'''
        command = ['ssh', '-T', '-o', 'ServerAliveInterval=4', '-o', 'ServerAliveCountMax=2',
                   *json.loads(probe.stdout), run_server]
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW) as child:
            try:
                def send(data):
                    child.stdin.write(data)
                    child.stdin.flush()
                yield SimpleNamespace(port='SSH по USB', write=send, read=child.stdout.read,
                                      readline=child.stdout.readline)
            finally:
                child.terminate()


def read_frame(port, previous=b"-"):
    port.write(b"GET " + previous + b"\n")
    match = HEADER.fullmatch(port.readline(100))
    if not match:
        raise OSError("Нет ответа от службы экрана")
    size, digest = int(match[1]), match[2]
    if size == 0 and digest == previous:
        return digest, None
    if not 0 < size <= LIMIT:
        raise ValueError("Некорректный размер кадра")
    png = port.read(size)
    if len(png) != size or hashlib.sha256(png).hexdigest().encode() != digest:
        raise OSError("Ошибка передачи кадра")
    with Image.open(io.BytesIO(png)) as im:
        if im.format != "PNG" or im.size != SIZE:
            raise ValueError("Неизвестный формат экрана")
        im.verify()
    return digest, png


def shared_buffer():
    return mmap.mmap(-1, SHARED.size + LIMIT, tagname=r"Local\K800Screen.Frame.v1")


def publish(buf, digest, png):
    # Mark writes in progress so another process cannot save half of a frame.
    seq, _, size, _ = SHARED.unpack_from(buf)
    seq = (seq + 2) & 0xFFFFFFFE
    struct.pack_into("<I", buf, 0, seq | 1)
    if png is not None:
        size = len(png)
        buf[SHARED.size:SHARED.size + size] = png
    SHARED.pack_into(buf, 0, seq | 1, time.monotonic(), size, bytes.fromhex(digest.decode()))
    struct.pack_into("<I", buf, 0, seq)


def shared_frame(buf):
    for _ in range(3):
        state = buf[:SHARED.size]
        seq, heartbeat, size, digest = SHARED.unpack(state)
        if seq & 1 or not 0 < size <= LIMIT or not 0 <= time.monotonic() - heartbeat <= 2:
            continue
        png = buf[SHARED.size:SHARED.size + size]
        if buf[:SHARED.size] == state and hashlib.sha256(png).digest() == digest:
            return png
    return None


def capture_once(path):
    with shared_buffer() as buf:
        png = shared_frame(buf)
        if png is None:
            with connect() as port:
                _, png = read_frame(port)
    path.write_bytes(png)


def monitor(stop, notify):
    with shared_buffer() as buf:
        while not stop.is_set():
            try:
                with connect() as port:
                    digest = b"-"
                    try:
                        while not stop.is_set():
                            digest, png = read_frame(port, digest)
                            publish(buf, digest, png)
                            if png is not None:
                                notify(port.port + " · 1024 × 600", png)
                            stop.wait(0.25)
                    finally:
                        buf[:SHARED.size] = bytes(SHARED.size)
            except (OSError, ValueError) as err:
                # Another viewer may already own the serial port.
                png = shared_frame(buf)
                if png is None:
                    notify(str(err), None)
                else:
                    notify("K800 · 1024 × 600", png)
                stop.wait(0.8)


def window():
    root = tk.Tk()
    root.title("Экран K800")
    root.geometry("860x552")
    root.minsize(480, 320)
    bar = ttk.Frame(root, padding=(12, 8))
    bar.pack(fill="x")
    status = tk.StringVar(value="Ожидание K800 по USB")
    ttk.Label(bar, textvariable=status).pack(side="left")
    latest = None

    def save():
        if latest:
            path = filedialog.asksaveasfilename(defaultextension=".png", initialfile="K800.png",
                                                filetypes=[("Изображение PNG", "*.png")])
            if path:
                try:
                    Path(path).write_bytes(latest)
                except OSError as err:
                    messagebox.showerror("Сохранение снимка", str(err))

    button = ttk.Button(bar, text="Сохранить PNG…", command=save, state="disabled")
    button.pack(side="right")
    canvas = tk.Canvas(root, bg="#192631", highlightthickness=0)
    canvas.pack(fill="both", expand=True)
    picture = canvas.create_image(0, 0, anchor="center")
    source = None

    def draw(_=None):
        if source is None:
            canvas.itemconfigure(picture, image="")
            return
        width, height = canvas.winfo_width(), canvas.winfo_height()
        scale = min(width / SIZE[0], height / SIZE[1])
        dest = tuple(max(1, round(n * scale)) for n in SIZE)
        canvas.photo = ImageTk.PhotoImage(source.resize(dest, Image.Resampling.BILINEAR))
        canvas.coords(picture, width / 2, height / 2)
        canvas.itemconfigure(picture, image=canvas.photo)

    canvas.bind("<Configure>", draw)
    events = queue.Queue(maxsize=1)
    stop = threading.Event()

    def notify(label, png):
        try:
            events.get_nowait()
        except queue.Empty:
            pass
        events.put_nowait((label, png))

    def refresh():
        nonlocal latest, source
        try:
            label, png = events.get_nowait()
        except queue.Empty:
            pass
        else:
            status.set(label)
            if latest != png:
                latest = png
                source = Image.open(io.BytesIO(png)).convert("RGB") if png else None
                button.configure(state="normal" if png else "disabled")
                draw()
        root.after(100, refresh)

    threading.Thread(target=monitor, args=(stop, notify), daemon=True).start()
    root.protocol("WM_DELETE_WINDOW", lambda: (stop.set(), root.destroy()))
    refresh()
    root.mainloop()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--snapshot", type=Path, metavar="PNG")
    args = parser.parse_args()
    if args.snapshot:
        try:
            capture_once(args.snapshot)
        except (OSError, ValueError) as err:
            if sys.stderr is not None:
                print(err, file=sys.stderr)
            sys.exit(1)
    else:
        window()
