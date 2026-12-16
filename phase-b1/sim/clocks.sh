#!/usr/bin/env bash
# Run both fixed video modes with the installed Vivado UNISIM models.
set -eo pipefail
base=$(cd "$(dirname "$0")/.." && pwd)
source "$base/flow/environment.sh"
mkdir "${1:?Provide a new scratch directory}"
cd "$1"
export TMPDIR="$PWD"
for mode in ntsc pal; do
    mkdir "$mode"
    (
        cd "$mode"
        flags=()
        if [[ $mode == pal ]]; then flags=(-d PAL); fi
        xvlog -sv "${flags[@]}" "$base/rtl/clocks.sv" "$base/sim/clocks_tb.sv" \
            "$XILINX_VIVADO/data/verilog/src/glbl.v"
        xelab -mt off -L unisims_ver work.clocks_tb work.glbl -s clocks
        xsim clocks -runall | tee simulation.log
        grep -q '^PASS,clocks,' simulation.log
    )
done
