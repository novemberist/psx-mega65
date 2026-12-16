#!/usr/bin/env bash
# Standalone controller check. The integrated probe has a separate testbench.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
out="$PWD/build/phase-a/sim"
mkdir -p "$out"
echo mhz,requests,cycles,reads,writes,masked_bytes,refreshes,max_refresh_gap,max_inflight
if [ "$#" -eq 0 ]; then set -- 100 133 162; fi
for mhz in "$@"; do
    case "$mhz" in 100|110|133|162) ;; *) exit 2 ;; esac
    obj="$out/controller-$mhz"
    verilator --cc --exe --build -j 4 -Wall -GMHZ="$mhz" -CFLAGS "-DTEST_MHZ=$mhz" \
        --Mdir "$obj" --top-module u44_controller phase-a/rtl/u44_controller.sv \
        "$PWD/phase-a/sim/controller.cpp" > "$obj.log"
    "$obj/Vu44_controller"
done
