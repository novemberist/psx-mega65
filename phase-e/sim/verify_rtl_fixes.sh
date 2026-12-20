#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
export PATH="$ROOT/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$ROOT/build/phase-e/verilator/rtl_fixes"
LOG_DIR="$ROOT/results/phase-e/sim"
mkdir -p "$OUT" "$LOG_DIR"

verilator --binary -j 1 -Wall --timescale 1ns/1ps \
    -Iphase-b2/rtl -Iphase-c/rtl -Iphase-d/rtl -Iphase-e/rtl \
    --Mdir "$OUT" --top-module rtl_fixes_tb \
    phase-b2/rtl/b2_async_fifo.sv \
    phase-b2/rtl/b2_arbiter.sv \
    phase-c/rtl/c2_cpu_bridge.sv \
    phase-d/rtl/d1_audio_fir.sv \
    phase-d/rtl/d1_audio_path.sv \
    phase-d/rtl/d2_cd_ring.sv \
    phase-d/rtl/d3_memcard_store.sv \
    phase-e/rtl/e2_qnice_bridge.sv \
    phase-e/sim/rtl_fixes_tb.sv > "$OUT/build.log" 2>&1

"$OUT/Vrtl_fixes_tb" < /dev/null | tee "$LOG_DIR/rtl_fixes.log"
grep -q "^ALL_RTL_FIXES_PASSED$" "$LOG_DIR/rtl_fixes.log"
