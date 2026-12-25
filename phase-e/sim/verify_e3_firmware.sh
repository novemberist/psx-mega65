#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-e/psx-stage/inputs"
M2M_STAGE="$ROOT/build/phase-e/m2m-stage"
XSIM_DIR="$ROOT/build/phase-e/e3_firmware_xsim"
LOG_DIR="$ROOT/results/phase-e/sim"

python3 "$ROOT/phase-e/flow/stage_m2m.py"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR/pos" "$XSIM_DIR/neg" "$XSIM_DIR/fault" "$LOG_DIR"
export TMPDIR="$XSIM_DIR"
cp "$M2M_STAGE/CORE/m2m-rom/m2m-rom.rom" "$XSIM_DIR/m2m-rom.rom"

python3 "$ROOT/phase-e/sim/gen_e3_sd_img.py" --self-test
POS_META="$(python3 "$ROOT/phase-e/sim/gen_e3_sd_img.py" -o "$XSIM_DIR/pos/e3_sd.hex")"
python3 "$ROOT/phase-e/sim/gen_e3_sd_img.py" --no-bios -o "$XSIM_DIR/neg/e3_sd.hex" >/dev/null
echo "POS_META: $POS_META"

eval "$(echo "$POS_META" | tr ',' '\n' | sed 's/^/META_/')"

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

    xvlog --sv -work work \
        "$ROOT/phase-b2/rtl/b2_async_fifo.sv" \
        "$ROOT/phase-c/rtl/c2_cpu_bridge.sv" \
        "$ROOT/phase-d/rtl/d2_cd_ring.sv" \
        "$ROOT/phase-d/rtl/d3_memcard_store.sv" \
        "$ROOT/phase-e/rtl/e2_qnice_bridge.sv" \
        "$ROOT/phase-e/sim/e3_firmware_tb.sv"

    xelab -relax work.e3_firmware_tb -s e3_fw_sim --debug off \
        -generic_top "EXP_BIOS_CRC=32'h${META_bios_crc}" \
        -generic_top "EXP_BIOS_W0=64'h${META_bios_w0}" \
        -generic_top "EXP_BIOS_WLAST=64'h${META_bios_wlast}" \
        -generic_top "EXP_LBA180_W0=16'h${META_lba180_w0}" \
        -generic_top "EXP_LBA180_CRC=32'h${META_lba180_crc}" \
        -generic_top "EXP_MC_INIT_CRC=32'h${META_mc_init_crc}" \
        -generic_top "EXP_MC_MOD_CRC=32'h${META_mc_mod_crc}" \
        -generic_top "EXP_INDEX01_T1=32'h${META_index01_t1}"
) > "$LOG_DIR/e3_firmware_build.log" 2>&1

ln -s "$XSIM_DIR/xsim.dir" "$XSIM_DIR/pos/xsim.dir"
ln -s "$XSIM_DIR/xsim.dir" "$XSIM_DIR/neg/xsim.dir"
ln -s "$XSIM_DIR/xsim.dir" "$XSIM_DIR/fault/xsim.dir"
cp "$XSIM_DIR/pos/e3_sd.hex" "$XSIM_DIR/fault/e3_sd.hex"
cp "$M2M_STAGE/CORE/m2m-rom/m2m-rom.rom" "$XSIM_DIR/fault/m2m-rom.rom"
# The first read of the CD sector for LBA 180 and the 100th MemCard write fail; both must recover on their own
echo "${META_lba180_sd_lba} 100" > "$XSIM_DIR/fault/e3_fault.txt"
cp "$M2M_STAGE/CORE/m2m-rom/m2m-rom.rom" "$XSIM_DIR/pos/m2m-rom.rom"
cp "$M2M_STAGE/CORE/m2m-rom/m2m-rom.rom" "$XSIM_DIR/neg/m2m-rom.rom"

LOG="$LOG_DIR/e3_firmware.log"
: > "$LOG"
(
    cd "$XSIM_DIR/pos"
    xsim e3_fw_sim -runall < /dev/null
) | tee -a "$LOG"
grep -q "^PASS_E3_FIRMWARE," "$LOG"
grep -q "E3_SD_WRITE lba=${META_mc_start_lba}" "$LOG"
grep -q "E3_SD_WRITE_CRC wr_cnt=256 lba=${META_mc_start_lba} crc=${META_mc_mod_crc}" "$LOG"

(
    cd "$XSIM_DIR/neg"
    xsim e3_fw_sim -testplusarg NEG_NO_BIOS=1 -runall < /dev/null
) | tee -a "$LOG"
grep -q "^PASS_E3_NEG_NO_BIOS,reset_kept=1,uart_err=1$" "$LOG"

FAULT_LOG="$LOG_DIR/e3_sd_fault.log"
(
    cd "$XSIM_DIR/fault"
    xsim e3_fw_sim -runall < /dev/null
) | tee "$FAULT_LOG"
grep -q "E3_SD_FAULT read_lba=${META_lba180_sd_lba}" "$FAULT_LOG"
grep -q "E3_SD_FAULT write=100" "$FAULT_LOG"
[[ "$(grep -c "E3_SD_RECOVERED" "$FAULT_LOG")" == 2 ]]
grep -q "^PASS_E3_FIRMWARE," "$FAULT_LOG"
echo "PASS_E3_SD_FAULT,read_recovered=1,write_recovered=1" | tee -a "$LOG"

echo "ALL_E3_FIRMWARE_PASSED" | tee -a "$LOG"
