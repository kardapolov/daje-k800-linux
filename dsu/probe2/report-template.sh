#!/bin/bash
set -euo pipefail
out=$1
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkfs.fat -C -n K800REPORT report.fat 4096 >/dev/null
python3 -c 'from pathlib import Path; Path("blank").write_bytes(b"EMPTY HOST TEMPLATE".ljust(4096, b" "))'
mcopy -i report.fat blank ::BOOT.TXT
python3 - <<'PY'
from pathlib import Path
img = Path("report.fat").read_bytes()
block = Path("blank").read_bytes()
offset = img.find(block)
assert offset >= 0 and offset % 512 == 0 and img.count(block) == 1
Path("report-sector").write_text(str(offset // 512) + "\n")
PY
cp report.fat test.fat
printf 'simulated shell result\n' | dd of=test.fat bs=512 seek="$(cat report-sector)" conv=notrunc status=none
mtype -i test.fat ::BOOT.TXT >test.txt
grep -q '^simulated shell result' test.txt
fsck.fat -n test.fat >/dev/null
install -m 644 report.fat report-sector "$out/"
