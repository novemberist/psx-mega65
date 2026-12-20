#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-e/psx-stage/inputs"
XSIM_DIR="$ROOT/build/phase-e/e2_qnice_xsim"
LOG_DIR="$ROOT/results/phase-e/sim"

if [[ ! -f "$STAGE_IN/psx.lst" ]]; then
    python3 "$ROOT/phase-e/flow/stage_m2m.py"
fi

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$LOG_DIR"
export TMPDIR="$XSIM_DIR"

python3 "$ROOT/phase-d/sim/gen_d_bios.py" --self-test
python3 "$ROOT/phase-d/sim/gen_d_bios.py" -o "$XSIM_DIR/d_bios.hex"
python3 "$ROOT/phase-d/sim/gen_synth_p65.py" -o "$XSIM_DIR" -n 64
cp "$ROOT/phase-d/rtl/audio_coeff_112.hex" "$XSIM_DIR/audio_coeff_112.hex"

cd "$XSIM_DIR"

echo "=== Compiling full Phase D VHDL + d_psx_core + b1_clocks ==="
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/SyncFifoFallThroughMLAB.vhd"
while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    [[ -z "$item" ]] && continue
    xvhdl -2008 -work work "$STAGE_IN/$item"
done < "$STAGE_IN/psx.lst"
xvhdl -2008 -work work "$ROOT/phase-d/rtl/d_psx_core.vhd"

echo "=== Compiling Phase E SV subsystem & QNICE end-to-end TB ==="
xvlog -sv -work work \
    "$ROOT/phase-a/rtl/u44_controller.sv" \
    "$ROOT/phase-b1/rtl/clocks.sv" \
    "$ROOT/phase-b2/rtl/b2_async_fifo.sv" \
    "$ROOT/phase-b2/rtl/b2_arbiter.sv" \
    "$ROOT/phase-b3/rtl/b3_video_tap.sv" \
    "$ROOT/phase-c/rtl/c_spu_local.sv" \
    "$ROOT/phase-c/rtl/c2_cpu_bridge.sv" \
    "$ROOT/phase-c/sim/c_sdram_model.sv" \
    "$ROOT/phase-d/rtl/d1_audio_fir.sv" \
    "$ROOT/phase-d/rtl/d1_audio_path.sv" \
    "$ROOT/phase-d/rtl/d2_cd_ring.sv" \
    "$ROOT/phase-d/rtl/d3_memcard_store.sv" \
    "$ROOT/phase-e/rtl/e1_vram_bridge.sv" \
    "$ROOT/phase-e/rtl/e1_pad_mapper.sv" \
    "$ROOT/phase-e/rtl/e1_sdram_phy.sv" \
    "$ROOT/phase-e/rtl/e2_qnice_bridge.sv" \
    "$ROOT/phase-e/rtl/e1_psx_m2m_core.sv" \
    "$ROOT/phase-e/sim/e2_qnice_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

echo "=== Elaborating e2_qnice_tb (110 MHz BANK_MODE=3) ==="
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
    work.e2_qnice_tb work.glbl -s e2_qnice_sim > "$LOG_DIR/e2_qnice_elab.log"

echo "=== Running Phase E QNICE MMIO end-to-end XSim simulation ==="
nice -n 10 xsim e2_qnice_sim -runall < /dev/null | tee "$LOG_DIR/e2_qnice.log"
grep -q "^PASS_E2_QNICE," "$LOG_DIR/e2_qnice.log"
echo "ALL_E2_QNICE_PASSED" | tee -a "$LOG_DIR/e2_qnice.log"
