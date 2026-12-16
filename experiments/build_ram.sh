#!/usr/bin/env bash
# Usage: build_ram.sh /path/to/PSX_MiSTer /new/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?PSX_MiSTer checkout required}")
mkdir "${2:?New build directory required}"
cd "$2"
ln -s "$source_dir" psx
mkdir work
cd work
python3 "$base/prepare_vhdl.py"
args=(--std=08 -frelaxed)
cp ../psx/sim/system/src/mem/dpram.vhd reference_ram.vhd
ghdl -a "${args[@]}" --work=reference reference_ram.vhd
ghdl -a "${args[@]}" --work=candidate dpram.vhd
ghdl -a "${args[@]}" "$base/ram_probe.vhd"
ghdl -e "${args[@]}" ram_probe
# Extract all distinct address and data widths from the pinned RTL.
python3 - <<'PY' >widths.txt
from pathlib import Path
import re
widths=set()
for name in Path("../psx/rtl").glob("*.vhd"):
    for match in re.finditer(r"entity (?:work|mem)\.dpram_dif\s+generic map\s*\((.*?)\)",
                             name.read_text(),re.I|re.S):
        numbers = tuple(map(int, re.findall(r"=>\s*(\d+)",match[1])))
        assert len(numbers)==4
        widths.add(numbers)
assert len(widths)==8
for numbers in sorted(widths):
    print(*numbers)
PY
while read -r aa wa ab wb; do
  ./ram_probe -gaa="$aa" -gwa="$wa" -gab="$ab" -gwb="$wb" --ieee-asserts=disable --assert-level=error
done <widths.txt 2>&1 | sed -E 's#^/.*/ram_probe.vhd:#ram_probe.vhd:#' | tee ram-probe.log
