#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-d/core-stage/inputs"
XSIM_DIR="$ROOT/build/phase-d/memcard_xsim"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR"
export TMPDIR="$XSIM_DIR"

cd "$XSIM_DIR"
echo "=== Compiling memcard + joypad_mem VHDL + d3_memcard_store SV ==="
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work work "$STAGE_IN/rtl/memcard.vhd"
xvhdl -2008 -work work "$STAGE_IN/rtl/joypad_mem.vhd"

xvlog -sv -work work \
    "$ROOT/phase-d/rtl/d3_memcard_store.sv" \
    "$ROOT/phase-d/sim/d3_memcard_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

echo "=== Elaborating d3_memcard_tb ==="
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.d3_memcard_tb work.glbl -s memcard_sim > "$XSIM_DIR/elab.log"

echo "=== Running d3_memcard XSim simulation ==="
nice -n 10 xsim memcard_sim -runall < /dev/null | tee "$XSIM_DIR/sim.log"
grep -q "^PASS_D3_MEMCARD," "$XSIM_DIR/sim.log"
if grep -q "^ERROR:" "$XSIM_DIR/sim.log"; then
    exit 1
fi
echo "ALL_D3_MEMCARD_PASSED"
