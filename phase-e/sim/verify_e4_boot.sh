#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-e/psx-stage/inputs"
M2M_STAGE="$ROOT/build/phase-e/m2m-stage"
XSIM_DIR="$ROOT/build/phase-e/e4_boot_xsim"
LOG_DIR="$ROOT/results/phase-e/sim"

python3 "$ROOT/phase-e/flow/stage_m2m.py"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$LOG_DIR"
export TMPDIR="$XSIM_DIR"

python3 "$ROOT/phase-e/sim/gen_e3_sd_img.py" --self-test
E4_META="$(python3 "$ROOT/phase-e/sim/gen_e3_sd_img.py" --mc-pattern e4 -o "$XSIM_DIR/e3_sd.hex")"
echo "E4_META: $E4_META"
eval "$(echo "$E4_META" | tr ',' '\n' | sed 's/^/META_/')"

cp "$M2M_STAGE/CORE/m2m-rom/m2m-rom.rom" "$XSIM_DIR/m2m-rom.rom"
cp "$ROOT/phase-d/rtl/audio_coeff_112.hex" "$XSIM_DIR/audio_coeff_112.hex"

(
    cd "$XSIM_DIR"
    python3 - <<PYEOF
from pathlib import Path
s = Path("$M2M_STAGE/M2M/QNICE/vhdl/cycle_counter.vhd").read_text()
old = '            when "11" => data_out <= "00000000000000" & cycle_is_counting & \'0\';\n'
assert old in s
Path("$XSIM_DIR/cycle_counter.vhd").write_text(s.replace(old, old + "            when others => null;\n", 1))

sdm = Path("$M2M_STAGE/M2M/vhdl/QNICE/sdmux.vhd").read_text()
old_sdm = "constant RESET_MAX_CNT      : integer := (CPU_CLOCK_HZ / (1000 / TIME_CTRL_RESET_MS)) - 1;"
assert old_sdm in sdm
Path("$XSIM_DIR/sdmux.vhd").write_text(sdm.replace(old_sdm, "constant RESET_MAX_CNT      : integer := 16;", 1))

rf = Path("$M2M_STAGE/M2M/QNICE/vhdl/register_file.vhd").read_text()
old_rf = "signal LowerRegisterWindow : rega;\nsignal UpperRegisters      : upper_register_array;"
new_rf = "signal LowerRegisterWindow : rega := (others => x\"0000\");\nsignal UpperRegisters      : upper_register_array := (others => x\"0000\");"
assert old_rf in rf
Path("$XSIM_DIR/register_file.vhd").write_text(rf.replace(old_rf, new_rf, 1))
PYEOF

    echo "=== Compiling full Phase D VHDL + d_psx_core ==="
    xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
    xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
    xvhdl -2008 -work mem "$STAGE_IN/rtl/SyncFifoFallThroughMLAB.vhd"
    while IFS= read -r item; do
        item="${item#"${item%%[![:space:]]*}"}"
        [[ -z "$item" ]] && continue
        xvhdl -2008 -work work "$STAGE_IN/$item"
    done < "$STAGE_IN/psx.lst"
    xvhdl -2008 -work work "$ROOT/phase-d/rtl/d_psx_core.vhd"

    echo "=== Compiling QNICE SoC + config.vhd + e3_sdcard_sim ==="
    xvhdl -2008 -work work \
        "$XSIM_DIR/cycle_counter.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/EAE.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/cpu_constants.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/tools.vhd" \
        "$M2M_STAGE/M2M/vhdl/QNICE/qnice_globals.vhd" \
        "$M2M_STAGE/M2M/vhdl/av_pipeline/video_modes_pkg.vhd" \
        "$M2M_STAGE/CORE/vhdl/globals.vhd" \
        "$M2M_STAGE/CORE/vhdl/config.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/alu_shifter.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/alu.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/basic_uart.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/block_ram.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/block_rom.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/bus_uart.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/fifo.vhd" \
        "$XSIM_DIR/register_file.vhd" \
        "$M2M_STAGE/M2M/QNICE/vhdl/qnice_cpu.vhd" \
        "$XSIM_DIR/sdmux.vhd" \
        "$ROOT/phase-e/sim/e3_sdcard_sim.vhd" \
        "$M2M_STAGE/M2M/vhdl/QNICE/qnice_mmio.vhd" \
        "$M2M_STAGE/M2M/vhdl/QNICE/qnice.vhd"

    echo "=== Compiling Phase E SV subsystem & Joint E4 TB ==="
    xvlog --sv -work work \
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
        "$ROOT/phase-e/rtl/e1_mouse_decoder.sv" \
        "$ROOT/phase-e/rtl/e1_pad_mapper.sv" \
        "$ROOT/phase-e/rtl/e1_sdram_phy.sv" \
        "$ROOT/phase-e/rtl/e2_qnice_bridge.sv" \
        "$ROOT/phase-e/rtl/e1_psx_m2m_core.sv" \
        "$ROOT/phase-e/sim/e4_boot_tb.sv"
    xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

    echo "=== Elaborating e4_boot_tb ==="
    nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
        work.e4_boot_tb work.glbl -s e4_boot_sim --debug off \
        -generic_top "EXP_BIOS_CRC=32'h${META_bios_crc}" \
        -generic_top "EXP_MC_INIT_CRC=32'h${META_mc_init_crc}" \
        -generic_top "EXP_MC_MOD_CRC=32'h${META_mc_mod_crc}"
) > "$LOG_DIR/e4_boot_build.log" 2>&1

LOG="$LOG_DIR/e4_boot.log"
: > "$LOG"
(
    cd "$XSIM_DIR"
    nice -n 10 xsim e4_boot_sim -runall < /dev/null
) | tee -a "$LOG"

grep -q "^PASS_E4_JOINT_BOOT," "$LOG"
grep -q "E3_SD_WRITE_CRC wr_cnt=256 lba=${META_mc_start_lba} crc=${META_mc_mod_crc}" "$LOG"
echo "ALL_E4_JOINT_BOOT_PASSED" | tee -a "$LOG"
