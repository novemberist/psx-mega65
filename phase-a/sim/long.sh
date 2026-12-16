#!/usr/bin/env bash
# Synthetic boundary tests for the long-window counters, without wall-clock delay.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
mkdir -p build/phase-a/sim
for mhz in 100 133 162; do
    binary="build/phase-a/sim/long-$mhz"
    iverilog -g2012 -s long_tb -Plong_tb.MHZ="$mhz" -Iphase-a/rtl -o "$binary" \
        phase-a/rtl/*.sv phase-a/sim/long_tb.sv
    output=$(vvp "$binary") || { printf '%s\n' "$output" >&2; exit 1; }
    printf '%s\n' "$output" | grep '^boundary'
done
