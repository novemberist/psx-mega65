#!/usr/bin/env bash
# Build the pin-level simulator. Arguments: MHz, FAST (0/1), window in ms.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
mhz=$1
fast=$2
length=$3
quota=${4:-5}
[[ "$quota" =~ ^([0-9]|1[0-5])$ ]] || exit 2
case "$mhz" in 100|110|133|162) ;; *) exit 2 ;; esac
case "$fast" in 0|1) ;; *) exit 2 ;; esac
[[ "$length" =~ ^[1-9][0-9]{1,6}$ ]] && (( length <= 1800000 )) || exit 2
out="$PWD/build/phase-a/sim/probe-$mhz-$fast-$length-$quota"
mkdir -p "$out"
verilator --cc --exe --build -j 4 -Wall -Iphase-a/rtl -GMHZ="$mhz" -GFAST="$fast" \
    -GCPU_QUOTA="$quota" -GSHORT_MS="$length" --Mdir "$out" --top-module probe_tb \
    -CFLAGS "-DTEST_MHZ=$mhz -DFAST_TEST=$fast -DTEST_MS=$length" \
    phase-a/rtl/*.sv phase-a/sim/probe_tb.sv "$PWD/phase-a/sim/probe.cpp" > "$out/build.log"
echo "$out/Vprobe_tb"
