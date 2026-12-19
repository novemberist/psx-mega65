#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OOC_DIR="$ROOT/build/phase-b2/ooc/sdr110_bm3"
FUNCSIM="$OOC_DIR/b2_subsystem_funcsim.v"
WORK_DIR="$ROOT/build/phase-b2/postsynth_xsim"

if [[ ! -f "$FUNCSIM" ]]; then
    echo "Missing synthesized netlist: $FUNCSIM" >&2
    exit 1
fi

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
export TMPDIR="$WORK_DIR"
cd "$WORK_DIR"

echo "=== Compiling Vivado funcsim netlist & Phase B2 testbench ==="
xvlog -work work "$FUNCSIM"
xvlog -sv -work work \
    "$ROOT/phase-b2/rtl/b2_cpu_load.sv" \
    "$ROOT/phase-b2/rtl/b2_sequencer.sv" \
    "$ROOT/phase-b2/sim/sdram_model.sv" \
    "$ROOT/phase-b2/sim/postsynth_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

echo "=== Elaborating post-synth snapshot ==="
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.postsynth_tb work.glbl -s postsynth_110_bm3

echo "=== Running post-synth XSim verification ==="
nice -n 10 xsim postsynth_110_bm3 -runall < /dev/null | tee "$WORK_DIR/postsynth.log"
grep -q "^PASS,postsynth," "$WORK_DIR/postsynth.log"
echo "POSTSYNTH_PASSED"
