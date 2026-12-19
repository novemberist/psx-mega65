#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source phase-b1/flow/environment.sh
compat="$XILINX_VIVADO/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

stage="$PWD/build/phase-b2/gpu-stage"
root="$PWD"
if [[ ! -f "$stage/manifest.json" ]]; then
    python3 -B phase-b1/prepare.py --out "$stage" --target gpu
else
    python3 -B phase-b1/prepare.py --check "$stage" >/dev/null
fi

work="$PWD/build/phase-b2/xsim"
mkdir -p "$work"
cd "$work"
export TMPDIR="$work"

# Compile staged B1 GPU VHDL + wrappers once
xvhdl -work mem "$stage/inputs/rtl/memories.vhd"
xvhdl -2008 -work mem "$stage/inputs/rtl/fifos.vhd"
while IFS= read -r rel; do
    xvhdl -2008 -work work "$stage/inputs/$rel"
done < "$stage/inputs/psx.lst"
xvhdl -2008 -work work "$stage/inputs/rtl/graphics.vhd"

# Compile SystemVerilog sources
xvlog -sv -work work \
    "$stage/inputs/rtl/clocks.sv" \
    "$root/phase-b2/rtl/b2_async_fifo.sv" \
    "$root/phase-b2/rtl/b2_vram_bridge.sv" \
    "$root/phase-b2/rtl/b2_arbiter.sv" \
    "$root/phase-b2/rtl/b2_cpu_load.sv" \
    "$root/phase-b2/rtl/b2_sequencer.sv" \
    "$root/phase-a/rtl/u44_controller.sv" \
    "$root/phase-b2/sim/vram_ideal.sv" \
    "$root/phase-b2/sim/sdram_model.sv" \
    "$root/phase-b2/sim/gpu_golden_tb.sv" \
    "$root/phase-b2/sim/gpu_sdram_tb.sv" \
    "$XILINX_VIVADO/data/verilog/src/glbl.v"

# 1. Golden Integrity Suite (Mode 0)
nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip -generic_top "MODE=0" \
    work.gpu_golden_tb work.glbl -s sim_golden_0
nice -n 10 xsim sim_golden_0 -runall | tee golden_0.log
grep -q '^PASS,golden,mode=0,' golden_0.log
golden_sig=$(grep '^PASS,golden,mode=0,' golden_0.log | sed -E 's/.*crc=([0-9a-f]+,w0=[0-9a-f]+,w1=[0-9a-f]+,w2=[0-9a-f]+).*/\1/')
echo "Golden Mode 0 signature: $golden_sig"

# 2. SDRAM Co-simulation Mode 0 at 100 MHz across all 4 BANK_MODEs with 48 MB/s CPU load
for bm in 0 1 2 3; do
    nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
        -generic_top "MHZ=100" -generic_top "BANK_MODE=$bm" -generic_top "MODE=0" -generic_top "CPU_RATE=2" \
        work.gpu_sdram_tb work.glbl -s "sim_sdram_0_bm${bm}"
    nice -n 10 xsim "sim_sdram_0_bm${bm}" -runall | tee "sdram_0_bm${bm}.log"
    grep -q "^PASS,sdram,.*crc=${golden_sig}," "sdram_0_bm${bm}.log"
    if grep -qiE '^(Fatal:|Error:|.*Collision Error)' "sdram_0_bm${bm}.log"; then
        echo "Collision or error detected in sdram_0_bm${bm}.log" >&2
        exit 1
    fi
    echo "Matched golden CRC & GPUREAD for BANK_MODE=$bm!"
done

echo "ALL_COSIM_MODE0_PASSED"
