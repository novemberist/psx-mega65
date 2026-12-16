#!/usr/bin/env bash
# Capture physical 115200-baud frames from the cycle-accurate serial I/O.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
mhz=$1
case "$mhz" in 100|110|133|162) ;; *) exit 2 ;; esac
out="$PWD/build/phase-a/sim/serial-$mhz"
mkdir -p "$out/captures"
verilator --cc --exe --build -j 4 -Wall -Iphase-a/rtl -GMHZ="$mhz" --Mdir "$out" \
    --top-module serial_tb -CFLAGS "-DTEST_MHZ=$mhz" phase-a/rtl/*.sv \
    phase-a/sim/serial_tb.sv "$PWD/phase-a/sim/serial.cpp" > "$out/build.log"
"$out/Vserial_tb" "$out/captures"
