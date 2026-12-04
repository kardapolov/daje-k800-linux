"""Build Android 11 ARM libgsi with the K800 selector using the matching platform headers."""
import base64
import hashlib
import io
import os
import re
from pathlib import Path
import subprocess
import sys
import tarfile
from urllib.request import urlopen

if not __debug__:
    raise RuntimeError("Run Python without -O so archive and symbol checks are enabled")

here = Path(__file__).resolve().parent
work = here.parent / "build/k800-libgsi"
work.mkdir(exist_ok=True, parents=True)
tag = "android-11.0.0_r48"
if sys.argv[1:] == ["--extract-stock"]:
    from ramdisk import source
    import stat
    for name, attrs, body in source()[2]:
        if (name.startswith("system/lib/") and stat.S_ISREG(attrs[1])) or name in ("system/bin/linker", "system/bin/init"):
            target = work / "stock" / name
            target.parent.mkdir(exist_ok=True, parents=True)
            target.write_bytes(body)
    sys.exit(0)
if len(sys.argv) != 2 or not re.fullmatch(r"[A-Za-z0-9._-]{1,80}", sys.argv[1]):
    sys.exit("Usage: python build-gsi-selector.py OWNER_DEVICE_SERIAL")
serial_define = '-DK800_TARGET_SERIAL="' + sys.argv[1] + '"'
subprocess.run(["wsl", "-d", "Ubuntu-22.04", "--exec", "python3", Path(__file__).name, "--extract-stock"],
               cwd=here, check=True)
def fetch(repo, path, archive=False):
    endpoint = "+archive" if archive else "+"
    url = f"https://android.googlesource.com/platform/{repo}/{endpoint}/refs/tags/{tag}/{path}"
    with urlopen(url if archive else url + "?format=TEXT", timeout=45) as reply:
        data = reply.read()
    return data if archive else base64.b64decode(data)

for repo, prefix, dest in [("external/libcxx", "include", "cxx"), ("system/core", "base/include", "base"),
                           ("bionic", "libc/include", "bionic")]:
    directory = work / dest
    ready = directory / ".complete"
    if not ready.exists():
        with tarfile.open(fileobj=io.BytesIO(fetch(repo, prefix + ".tar.gz", True))) as tar:
            for entry in tar:
                if entry.isfile():
                    target = (directory / entry.name).resolve()
                    assert directory in target.parents
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(tar.extractfile(entry).read())
        ready.touch()
for name in ["libgsi.cpp", "include/libgsi/libgsi.h", "file_paths.h", "libgsi_private.h"]:
    target = work / "source" / name
    if not target.exists():
        target.parent.mkdir(exist_ok=True, parents=True)
        target.write_bytes(fetch("system/gsid", name))

text = (work / "source/libgsi.cpp").read_text()
anchor = "    return true;\n}\n\nbool UninstallGsi()"
assert text.count(anchor) == 1
text = 'extern "C" bool k800_choose_android(void);\nextern "C" void k800_trace(const char*, int);\n' + text.replace(anchor,
    '    if (k800_choose_android()) {\n        *error = "Android selected on K800";\n'
    '        return false;\n    }\n' + anchor)
for signature, stage in [("bool CanBootIntoGsi(std::string* error)", "eligibility"),
                         ("bool MarkSystemAsGsi()", "mark-booted")]:
    needle = signature + " {"
    assert text.count(needle) == 1
    text = text.replace(needle, needle + f'\n    k800_trace("{stage}", 0);')
(work / "selector-libgsi.cpp").parent.mkdir(exist_ok=True, parents=True)
(work / "selector-libgsi.cpp").write_text(text)

ndk = Path(os.environ.get("ANDROID_NDK_HOME", Path(os.environ["LOCALAPPDATA"]) /
           "Android/Sdk/ndk/28.2.13676358"))
bin_dir = ndk / "toolchains/llvm/prebuilt/windows-x86_64/bin"
cc = str(bin_dir / "clang.exe")
cxx = str(bin_dir / "clang++.exe")
common = ["--target=armv7a-linux-androideabi30", "-mthumb", "-fPIC", "-Os", "-g0",
          "-fstack-protector-strong", "-ffunction-sections", "-fdata-sections"]
subprocess.run([cc, *common, serial_define, "-std=gnu11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                "-c", str(here / "gsi-selector.c"), "-o", "selector.o"], cwd=work, check=True)
syslibs = work / "stock/system/lib"
assert (syslibs / "libgsi.so").exists(), "Extract stock system/lib from the verified boot ramdisk first"
subprocess.run([cxx, *common, "-std=c++17", "-nostdinc++", "-isystem", "cxx", "-isystem", "bionic", "-Ibase",
                "-Isource/include", "-Isource", "-fno-exceptions", "-fno-rtti",
                "-fvisibility-inlines-hidden", "-c", "selector-libgsi.cpp", "-o", "libgsi.o"],
               cwd=work, check=True)
def exports(path):
    table = subprocess.check_output([bin_dir / "llvm-readelf.exe", "--dyn-syms", "--wide", path], text=True)
    return {row[7] for line in table.splitlines() if len(row := line.split()) >= 8
            and row[4] in ("GLOBAL", "WEAK") and row[6] != "UND"}
expected = exports(syslibs / "libgsi.so")
assert len(expected) == 10 and all(symbol.startswith("_ZN7android3gsi") for symbol in expected)
(work / "exports.map").write_text("{ global:\n" + "".join(s + ";\n" for s in sorted(expected)) + "local: *; };\n")
subprocess.run([cxx, *common, "-nostdlib++", "-shared", "-Wl,--version-script,exports.map",
                "-Wl,-soname,libgsi.so,--no-undefined,--gc-sections,-z,now,-z,relro",
                "-Wl,-s", "libgsi.o", "selector.o", str(syslibs / "libbase.so"),
                str(syslibs / "libc++.so"), "-o", "libgsi.so"], cwd=work, check=True)
assert exports(work / "libgsi.so") == expected
print(hashlib.sha256((work / "libgsi.so").read_bytes()).hexdigest(), "libgsi.so")
