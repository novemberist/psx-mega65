#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
export PATH="$ROOT/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$ROOT/build/phase-e/verilator/pad"
LOG_DIR="$ROOT/results/phase-e/sim"
mkdir -p "$OUT" "$LOG_DIR"

verilator --binary -j 1 -Wall \
    --Mdir "$OUT" --top-module e1_pad_tb \
    phase-e/rtl/e1_pad_mapper.sv \
    phase-e/sim/e1_pad_tb.sv > "$OUT/build.log" 2>&1

"$OUT/Ve1_pad_tb" | tee "$LOG_DIR/e1_pad.log"
grep -q "^ALL_E1_PAD_PASSED$" "$LOG_DIR/e1_pad.log"
