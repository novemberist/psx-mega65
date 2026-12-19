#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"

OUT="$PWD/build/phase-c/verilator/cpu_bridge"
mkdir -p "$OUT"

verilator --cc --exe --build -j 4 -Wall \
    -Iphase-a/rtl -Iphase-a/sim -Iphase-b2/rtl -Iphase-c/rtl \
    -GMHZ=110 -GBANK_MODE=3 \
    --Mdir "$OUT" --top-module cpu_bridge_tb \
    -CFLAGS "-O2 -DTEST_MHZ=110 -DBANK_MODE=3 -I$PWD/phase-a/sim" \
    phase-a/rtl/u44_controller.sv \
    phase-b2/rtl/b2_async_fifo.sv \
    phase-b2/rtl/b2_vram_bridge.sv \
    phase-b2/rtl/b2_arbiter.sv \
    phase-c/rtl/c2_cpu_bridge.sv \
    phase-c/sim/cpu_bridge_tb.sv \
    "$PWD/phase-c/sim/cpu_bridge_tb.cpp" > "$OUT/build.log" 2>&1

"$OUT/Vcpu_bridge_tb"

echo "Running negative control..."
if "$OUT/Vcpu_bridge_tb" --negative >/dev/null 2>&1; then
    echo "ERROR: negative control unexpectedly passed!" >&2
    exit 1
fi
echo "PASS negative control caught injected mismatch"
echo "ALL_C2_BRIDGE_PASSED"
