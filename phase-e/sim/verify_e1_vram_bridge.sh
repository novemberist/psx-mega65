#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
export PATH="$ROOT/build/phase-a/oss-cad-suite/bin:$PATH"

LOG_DIR="$ROOT/results/phase-e/sim"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/e1_vram_bridge.log"
: > "$LOG"

for mode in 0 3; do
    out="$ROOT/build/phase-e/verilator/vram_bridge-110-$mode"
    mkdir -p "$out"
    verilator --cc --exe --build -j 1 -Wall \
        -Iphase-a/rtl -Iphase-a/sim -Iphase-b2/rtl -Iphase-e/rtl \
        -GMHZ=110 -GBANK_MODE="$mode" \
        --Mdir "$out" --top-module e1_vram_bridge_tb --prefix Vbridge_tb \
        -CFLAGS "-O2 -DTEST_MHZ=110 -DBANK_MODE=$mode -I$ROOT/phase-a/sim" \
        phase-a/rtl/u44_controller.sv \
        phase-b2/rtl/b2_async_fifo.sv \
        phase-b2/rtl/b2_arbiter.sv \
        phase-b2/rtl/b2_cpu_load.sv \
        phase-e/rtl/e1_vram_bridge.sv \
        phase-e/sim/e1_vram_bridge_tb.sv \
        "$ROOT/phase-b2/sim/bridge_tb.cpp" > "$out/build.log" 2>&1
    "$out/Vbridge_tb" | tee -a "$LOG"
done

echo "Running negative control..." | tee -a "$LOG"
if "$ROOT/build/phase-e/verilator/vram_bridge-110-3/Vbridge_tb" --negative >/dev/null 2>&1; then
    echo "ERROR: negative control unexpectedly passed!" >&2
    exit 1
fi
echo "PASS negative control caught injected mismatch" | tee -a "$LOG"
echo "ALL_E1_VRAM_BRIDGE_PASSED" | tee -a "$LOG"
