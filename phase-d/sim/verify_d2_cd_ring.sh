#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$PWD/build/phase-d/verilator/d2_cd_ring"
mkdir -p "$OUT"

verilator --cc --exe --build -j 4 -Wall \
    -Iphase-d/rtl \
    --Mdir "$OUT" --top-module d2_cd_ring_tb \
    -CFLAGS "-O2" \
    phase-d/rtl/d2_cd_ring.sv \
    phase-d/sim/d2_cd_ring_tb.sv \
    "$PWD/phase-d/sim/d2_cd_ring_tb.cpp" > "$OUT/build.log" 2>&1

"$OUT/Vd2_cd_ring_tb"

echo "Running negative control..."
if "$OUT/Vd2_cd_ring_tb" --negative >/dev/null 2>&1; then
    echo "ERROR: negative control unexpectedly passed!" >&2
    exit 1
fi
echo "PASS negative control caught injected mismatch"
echo "ALL_D2_CD_RING_PASSED"
