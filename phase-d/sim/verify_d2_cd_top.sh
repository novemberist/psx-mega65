#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-d/core-stage/inputs"
XSIM_DIR="$ROOT/build/phase-d/cd_top_xsim"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR"
export TMPDIR="$XSIM_DIR"

python3 "$ROOT/phase-d/sim/gen_synth_p65.py" -o "$XSIM_DIR" -n 64

cd "$XSIM_DIR"
echo "=== Compiling cd_top VHDL + d2_cd_ring SV ==="
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/SyncFifoFallThroughMLAB.vhd"
xvhdl -2008 -work work "$STAGE_IN/rtl/cd_xa_zigzag.vhd"
xvhdl -2008 -work work "$STAGE_IN/rtl/cd_xa.vhd"
xvhdl -2008 -work work "$STAGE_IN/rtl/cd_top.vhd"

xvlog -sv -work work \
    "$ROOT/phase-d/rtl/d2_cd_ring.sv" \
    "$ROOT/phase-d/sim/d2_cd_top_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

echo "=== Elaborating d2_cd_top_tb ==="
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.d2_cd_top_tb work.glbl -s cd_top_sim > "$XSIM_DIR/elab.log"

echo "=== Running d2_cd_top XSim simulation ==="
nice -n 10 xsim cd_top_sim -runall < /dev/null | tee "$XSIM_DIR/sim.log"
grep -q "^PASS_D2_CD_TOP," "$XSIM_DIR/sim.log"
if grep -q "^ERROR:" "$XSIM_DIR/sim.log"; then
    exit 1
fi
echo "ALL_D2_CD_TOP_PASSED"
