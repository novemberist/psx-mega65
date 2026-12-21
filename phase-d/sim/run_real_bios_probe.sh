#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-d/core-stage/inputs"
XSIM_DIR="$ROOT/build/phase-d/real_bios_xsim"
OUT_DIR="$ROOT/build/phase-d/real_bios"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$OUT_DIR"
export TMPDIR="$XSIM_DIR"

: "${PSX_BIOS:?Set PSX_BIOS=/path/to/bios.bin}"
: "${PSX_DISC:?Set PSX_DISC=/path/to/game.p65}"
python3 "$ROOT/phase-d/sim/prep_real_bios.py" -o "$XSIM_DIR" --bios "$PSX_BIOS" --disc "$PSX_DISC" --cd-sectors 64
cp "$ROOT/phase-d/rtl/audio_coeff_112.hex" "$XSIM_DIR/audio_coeff_112.hex"

cd "$XSIM_DIR"
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/SyncFifoFallThroughMLAB.vhd"
while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    [[ -z "$item" ]] && continue
    xvhdl -2008 -work work "$STAGE_IN/$item"
done < "$STAGE_IN/psx.lst"
xvhdl -2008 -work work "$ROOT/phase-d/rtl/d_psx_core.vhd"

xvlog -sv -work work \
    "$ROOT/phase-a/rtl/u44_controller.sv" \
    "$ROOT/phase-b2/rtl/b2_async_fifo.sv" \
    "$ROOT/phase-b2/rtl/b2_vram_bridge.sv" \
    "$ROOT/phase-b2/rtl/b2_arbiter.sv" \
    "$ROOT/phase-c/rtl/c_spu_local.sv" \
    "$ROOT/phase-c/rtl/c2_cpu_bridge.sv" \
    "$ROOT/phase-c/sim/c_sdram_model.sv" \
    "$ROOT/phase-d/rtl/d1_audio_fir.sv" \
    "$ROOT/phase-d/rtl/d1_audio_path.sv" \
    "$ROOT/phase-d/rtl/d2_cd_ring.sv" \
    "$ROOT/phase-d/rtl/d3_memcard_store.sv" \
    "$ROOT/phase-d/sim/d_real_bios_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.d_real_bios_tb work.glbl -s real_bios_sim > "$OUT_DIR/elab.log"

nice -n 10 xsim real_bios_sim -runall < /dev/null | tee "$OUT_DIR/sim.log"
grep -q "^PASS_REAL_BIOS_PROBE," "$OUT_DIR/sim.log"
echo "ALL_D4_REAL_BIOS_PASSED"
