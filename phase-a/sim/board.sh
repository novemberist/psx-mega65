#!/usr/bin/env bash
# Full simulation of the staged 100 MHz wrapper with test-only clock and I/O models.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
stage=${1:-build/phase-a/probe-100}
out="$PWD/build/phase-a/sim/board"
mkdir -p "$out"
python3 -B - "$stage" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0,"phase-a")
from check_project import check_stage
info = check_stage(Path(sys.argv[1]))
if info["target"] != "probe" or (info["clock"]["mhz"], info["clock"]["steps"]) != (100, 0):
    raise ValueError("This test models only the 100 MHz, 180 degree wrapper")
PY
verilator --cc --exe --build -j 1 -I"$stage/probe" --Mdir "$out" \
    --top-module board_tb "$stage"/probe/*.sv phase-a/sim/board_tb.sv \
    "$PWD/phase-a/sim/board.cpp" > "$out/build.log"
"$out/Vboard_tb" "$out/boot.frame"
python3 -B - "$out/boot.frame" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, "phase-a")
from measure import analyze
r = analyze(Path(sys.argv[1]).read_bytes(), origin="simulation")
expected = analyze(Path("results/phase-a/full/raw/q5-100-I.bin").read_bytes(), framed=False)
if (r["errors"] or r["profile"] != "I" or r["sequence"] != 1 or r["fast"]
        or r["measured_mhz"] != 100 or r["data_errors"]):
    raise ValueError(r)
for key in ("commands", "bist_reads", "max_inflight", "first_error", "max_refresh_gap"):
    if r[key] != expected[key]:
        raise ValueError(f"{key}: expected {expected[key]}, received {r[key]}")
print(r["origin"], r["profile"], r["commands"], "BL4, ratio", r["measured_mhz"], "MHz")
PY
