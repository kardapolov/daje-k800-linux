"""Rebuild the K800 v3 boot ramdisk from the verified stock backup in WSL."""
import ctypes
import hashlib
import stat
import struct
from pathlib import Path

if not __debug__:
    raise RuntimeError("Run Python without -O so stock image checks are enabled")

HERE = Path(__file__).resolve().parent
ORIGINALS = HERE.parent / "inputs/originals"
LZ4 = ctypes.CDLL("liblz4.so.1")
BLOCK = 8 << 20
MAGIC = bytes.fromhex("02214c18")


def unpack_lz4(data):
    assert data.startswith(MAGIC)
    pos = 4
    result = bytearray()
    buf = ctypes.create_string_buffer(BLOCK)
    while pos < len(data):
        size, = struct.unpack_from("<I", data, pos)
        pos += 4
        assert 0 < size <= len(data) - pos
        count = LZ4.LZ4_decompress_safe(data[pos:pos + size], buf, size, BLOCK)
        assert count > 0
        result.extend(buf.raw[:count])
        pos += size
    return bytes(result)


def pack_lz4(data):
    output = bytearray(MAGIC)
    buf = ctypes.create_string_buffer(LZ4.LZ4_compressBound(BLOCK))
    for pos in range(0, len(data), BLOCK):
        block = data[pos:pos + BLOCK]
        n = LZ4.LZ4_compress_default(block, buf, len(block), len(buf))
        assert n > 0
        output.extend(struct.pack("<I", n) + buf.raw[:n])
    return bytes(output)


def entries(data):
    pos = 0
    while data[pos:pos + 6] == b"070701":
        fields = [int(data[i:i + 8], 16) for i in range(pos + 6, pos + 110, 8)]
        pos += 110
        name = data[pos:pos + fields[11] - 1].decode()
        pos = (pos + fields[11] + 3) & ~3
        yield name, fields, data[pos:pos + fields[6]]
        pos = (pos + fields[6] + 3) & ~3
        if name == "TRAILER!!!":
            assert not any(data[pos:])
            return
    raise ValueError("Unexpected ramdisk archive")


def archive(records):
    raw = bytearray()
    for name, fields, body in records:
        encoded = name.encode() + b"\0"
        fields = fields.copy()
        fields[6], fields[11] = len(body), len(encoded)
        raw += b"070701" + b"".join(f"{n:08x}".encode() for n in fields) + encoded
        raw += bytes(-len(raw) % 4) + body
        raw += bytes(-len(raw) % 4)
    return bytes(raw) + bytes(-len(raw) % 512)


def source(vendor=False):
    if vendor:
        path, digest = "vendor_boot_a.img", "36a2b09676804e9c96a9fd0b6ac617e798fae19fba7db37b104b7267fa15cf03"
    else:
        path, digest = "boot_a.img", "38f1719df35c71fa872eeaf1fb71cc0e8b4a24d72e6ba125845e7c64d6e195a8"
    image = (ORIGINALS / path).read_bytes()
    assert hashlib.sha256(image).hexdigest() == digest
    if vendor:
        pos, size = 4096, struct.unpack_from("<I", image, 24)[0]
    else:
        kernel, size = struct.unpack_from("<II", image, 8)
        pos = 4096 + ((kernel + 4095) & ~4095)
        assert struct.unpack_from("<I", image, 40)[0] == 3
    records = list(entries(unpack_lz4(image[pos:pos + size])))
    return image, pos, records
