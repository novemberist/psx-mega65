#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-c/core-stage/inputs"
XSIM_DIR="$ROOT/build/phase-c/coldboot_xsim"
OUT_DIR="$ROOT/build/phase-c/coldboot"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$OUT_DIR"
export TMPDIR="$XSIM_DIR"

python3 "$ROOT/phase-c/sim/gen_mini_bios.py" --self-test
python3 "$ROOT/phase-c/sim/gen_mini_bios.py" -o "$XSIM_DIR/mini_bios.hex"

cd "$XSIM_DIR"

echo "=== Compiling full staged psx_mister VHDL + C3 wrapper ==="
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/SyncFifoFallThroughMLAB.vhd"
while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    [[ -z "$item" ]] && continue
    xvhdl -2008 -work work "$STAGE_IN/$item"
done < "$STAGE_IN/psx.lst"
xvhdl -2008 -work work "$ROOT/phase-c/rtl/c_psx_core.vhd"

echo "=== Compiling SV bridges, SDRAM controller/model, and cold-boot TB ==="
xvlog -sv -work work \
    "$ROOT/phase-a/rtl/u44_controller.sv" \
    "$ROOT/phase-b2/rtl/b2_async_fifo.sv" \
    "$ROOT/phase-b2/rtl/b2_vram_bridge.sv" \
    "$ROOT/phase-b2/rtl/b2_arbiter.sv" \
    "$ROOT/phase-b3/rtl/b3_video_tap.sv" \
    "$ROOT/phase-c/rtl/c_spu_local.sv" \
    "$ROOT/phase-c/rtl/c2_cpu_bridge.sv" \
    "$ROOT/phase-c/sim/c_sdram_model.sv" \
    "$ROOT/phase-c/sim/c_coldboot_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

echo "=== Elaborating coldboot_tb (110 MHz BANK_MODE=3) ==="
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.c_coldboot_tb work.glbl -s coldboot_sim > "$OUT_DIR/elab.log"

echo "=== Running cold-boot XSim simulation ==="
nice -n 10 xsim coldboot_sim -runall < /dev/null | tee "$OUT_DIR/sim.log"
grep -q "^PASS_COLDBOOT," "$OUT_DIR/sim.log"
echo "ALL_C4_COLDBOOT_PASSED"
