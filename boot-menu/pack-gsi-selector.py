"""Repack the K800 boot image with the menu and optionally prefer its DSU provider."""
import argparse
import ctypes
import hashlib
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

from ramdisk import BLOCK, HERE, LZ4, MAGIC, ORIGINALS, entries, source, unpack_lz4

def prefer_menu_provider(binary):
    """Reorder two adjacent DT_NEEDED entries, preserving all other executable bytes."""
    assert binary[:6] == b"\x7fELF\x01\x01"
    section_offset = struct.unpack_from("<I", binary, 32)[0]
    stride, count = struct.unpack_from("<HH", binary, 46)
    assert stride == 40
    sections = [struct.unpack_from("<10I", binary, section_offset + i * stride) for i in range(count)]
    dynamic, = [section for section in sections if section[1] == 6]
    strings = sections[dynamic[6]]
    assert strings[1] == 3 and dynamic[9] == 8
    needed = []
    for pos in range(dynamic[4], dynamic[4] + dynamic[5], 8):
        tag, value = struct.unpack_from("<II", binary, pos)
        if tag == 1:
            begin = strings[4] + value
            name = binary[begin:binary.index(b"\0", begin, strings[4] + strings[5])]
            needed.append((name, pos))
    left, = [p for n, p in needed if n == b"libfs_mgr.so"]
    right, = [p for n, p in needed if n == b"libgsi.so"]
    assert right == left + 8
    return binary[:left] + binary[right:right + 8] + binary[left:right] + binary[right + 8:]

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--prefer-selector", action="store_true")
prefer = parser.parse_args().prefer_selector
image, offset, original = source()
size = struct.unpack_from("<I", image, 12)[0]
ramdisk = unpack_lz4(image[offset:offset + size])
lib = "system/lib/libgsi.so"
files = {n: b for n, _, b in original}
old = files[lib]
new = (HERE.parent / "build/k800-libgsi/libgsi.so").read_bytes()
assert new[:5] == old[:5] == b"\x7fELF\x01" and new != old
changes = {lib: new}
if prefer:
    changes["system/bin/init"] = prefer_menu_provider(files["system/bin/init"])
cursor = 0
for name, attrs, body in original:
    start = (cursor + 110 + attrs[11] + 3) & ~3
    end = (start + len(body) + 3) & ~3
    if name in changes:
        replacement = changes[name]
        assert ramdisk[start:start + len(body)] == body
        prefix = bytearray(ramdisk[:start])
        prefix[cursor + 54:cursor + 62] = f"{len(replacement):08x}".encode()
        ramdisk = bytes(prefix) + replacement + bytes(-len(replacement) % 4) + ramdisk[end:]
        end = start + ((len(replacement) + 3) & ~3)
    cursor = end
ramdisk += bytes(-len(ramdisk) % 512)
packed = bytearray(MAGIC)
buf = ctypes.create_string_buffer(LZ4.LZ4_compressBound(BLOCK))
for cursor in range(0, len(ramdisk), BLOCK):
    part = ramdisk[cursor:cursor + BLOCK]
    n = LZ4.LZ4_compress_HC(part, buf, len(part), len(buf), 12)
    assert n > 0
    packed += struct.pack("<I", n) + buf.raw[:n]
payload = bytearray(image[:offset]) + packed
struct.pack_into("<I", payload, 12, len(packed))
payload += bytes(-len(payload) % 4096)
avb = [sys.executable, str(HERE.parent / "dsu/avbtool.py")]
info = subprocess.check_output(avb + ["info_image", "--image", str(ORIGINALS / "boot_a.img")], text=True)
assert re.search(r"^Algorithm:\s+NONE$", info, re.M)
salt = re.search(r"^\s*Salt:\s+([0-9a-f]+)$", info, re.M)[1]
with tempfile.TemporaryDirectory(dir=HERE) as tmp:
    boot = Path(tmp) / "boot.img"
    boot.write_bytes(payload)
    args = ["add_hash_footer", "--image", str(boot), "--partition_name", "boot",
            "--partition_size", str(len(image)), "--hash_algorithm", "sha256", "--salt", salt]
    for key, value in re.findall(r"^\s*Prop: (\S+) -> '([^']*)'$", info, re.M):
        args += ["--prop", key + ":" + value]
    subprocess.run(avb + args, check=True)
    subprocess.run(avb + ["verify_image", "--image", str(boot)], check=True)
    final = boot.read_bytes()
    assert len(final) == len(image) and final[:12] == image[:12] and final[16:offset] == image[16:offset]
    reopened = list(entries(unpack_lz4(final[offset:offset + len(packed)])))
    assert len(original) == len(reopened)
    for (name, attrs, body), (new_name, new_attrs, new_body) in zip(original, reopened):
        assert name == new_name and new_body == changes.get(name, body)
        assert new_attrs == attrs[:6] + [len(new_body)] + attrs[7:]
    filename = "boot-gsi-ordered.img" if prefer else "boot-gsi-trace.img"
    boot.replace(HERE / filename)
    print(f"ramdisk {size} -> {len(packed)} bytes, verified {len(original)} entries")
    print(hashlib.sha256(final).hexdigest(), filename)
