#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"

for mhz in 100 110; do
    for mode in 0 1 2 3; do
        out="$PWD/build/phase-b2/verilator/bridge-$mhz-$mode"
        mkdir -p "$out"
        verilator --cc --exe --build -j 4 -Wall \
            -Iphase-a/rtl -Iphase-a/sim -Iphase-b2/rtl \
            -GMHZ="$mhz" -GBANK_MODE="$mode" \
            --Mdir "$out" --top-module bridge_tb \
            -CFLAGS "-O2 -DTEST_MHZ=$mhz -DBANK_MODE=$mode -I$PWD/phase-a/sim" \
            phase-a/rtl/u44_controller.sv \
            phase-b2/rtl/b2_async_fifo.sv \
            phase-b2/rtl/b2_vram_bridge.sv \
            phase-b2/rtl/b2_arbiter.sv \
            phase-b2/rtl/b2_cpu_load.sv \
            phase-b2/sim/bridge_tb.sv \
            "$PWD/phase-b2/sim/bridge_tb.cpp" > "$out/build.log" 2>&1
        "$out/Vbridge_tb"
    done
done

echo "Running negative control..."
if "$PWD/build/phase-b2/verilator/bridge-100-0/Vbridge_tb" --negative >/dev/null 2>&1; then
    echo "ERROR: negative control unexpectedly passed!" >&2
    exit 1
fi
echo "PASS negative control caught injected mismatch"
