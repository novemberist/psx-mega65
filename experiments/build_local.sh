#!/usr/bin/env bash
# Usage: build_local.sh /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
mkdir -p "${1:?Build directory required}"
cd "$1"
# Use a synthetic 32-sector source with different data across RAM boundaries.
PYTHONPATH="$base/.." python3 -B - <<'PY'
from pathlib import Path
import struct
from tools import p65
import tempfile

with tempfile.TemporaryDirectory() as work:
    root = Path(work)
    raw = bytes((n ^ (n >> 5) ^ (n >> 12)) & 255 for n in range(32 * 2352))
    (root / "data.bin").write_bytes(raw)
    cue = root / "data.cue"
    cue.write_text("FILE data.bin BINARY\nTRACK 01 MODE2/2352\n INDEX 01 00:00:00\n")
    disc = root / "disc.p65"
    p65.pack(cue, disc)
    block, offset, _ = p65.sector_window(150, 182)
    body = disc.read_bytes()[block*512+offset:]
    assert raw == body
    Path("sector_words.hex").write_text("".join(f"{n:04x}\n" for n, in struct.iter_unpack("<H",body)))
PY
iverilog -g2012 -s local_buffers_tb -o local_tb "$base/local_buffers.v" "$base/local_buffers_tb.sv"
vvp local_tb | sed -E 's#^/.*/local_buffers_tb.sv:#local_buffers_tb.sv:#' | tee local.log
for top in spu_local cd_local; do
  yosys -Q -p "read_verilog $base/local_buffers.v; synth_xilinx -family xc7 -top $top -noiopad -noclkbuf; check -assert; tee -o $top.json stat -json -tech xilinx" >"$top.log" 2>&1
done
