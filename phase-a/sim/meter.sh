#!/usr/bin/env bash
# Independent frequency reference and 200 ns fault injection.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
mkdir -p build/phase-a/sim
for mhz in 100 133 162; do
    binary="build/phase-a/sim/meter-$mhz"
    iverilog -g2012 -s meter_tb -Pmeter_tb.MHZ="$mhz" -o "$binary" \
        phase-a/board/u44_meter.sv phase-a/sim/meter_tb.sv
    vvp "$binary" | grep '^frequency'
done
