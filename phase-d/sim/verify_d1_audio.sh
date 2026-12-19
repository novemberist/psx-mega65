#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$PWD/build/phase-d/verilator/d1_audio"
mkdir -p "$OUT"

python3 phase-d/flow/gen_audio_coeff.py --vectors-dir "$OUT"

verilator --cc --exe --build -j 4 -Wall \
    -Iphase-b2/rtl -Iphase-d/rtl \
    --Mdir "$OUT" --top-module d1_audio_tb \
    -CFLAGS "-O2" \
    phase-b2/rtl/b2_async_fifo.sv \
    phase-d/rtl/d1_audio_fir.sv \
    phase-d/rtl/d1_audio_path.sv \
    phase-d/sim/d1_audio_tb.sv \
    "$PWD/phase-d/sim/d1_audio_tb.cpp" > "$OUT/build.log" 2>&1

"$OUT/Vd1_audio_tb" --vectors "$OUT"

echo "Running negative control..."
if "$OUT/Vd1_audio_tb" --vectors "$OUT" --negative >/dev/null 2>&1; then
    echo "ERROR: negative control unexpectedly passed!" >&2
    exit 1
fi
echo "PASS negative control caught injected mismatch"
echo "ALL_D1_AUDIO_PASSED"
