#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
export PATH="$ROOT/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$ROOT/build/phase-e/verilator/mouse"
LOG_DIR="$ROOT/results/phase-e/sim"
mkdir -p "$OUT" "$LOG_DIR"

verilator --binary -j 1 -Wall \
    --Mdir "$OUT" --top-module e1_mouse_tb \
    phase-e/rtl/e1_mouse_decoder.sv \
    phase-e/sim/e1_mouse_tb.sv > "$OUT/build.log" 2>&1

"$OUT/Ve1_mouse_tb" | tee "$LOG_DIR/e1_mouse.log"
grep -q "^ALL_E1_MOUSE_PASSED$" "$LOG_DIR/e1_mouse.log"
