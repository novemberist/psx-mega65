#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
M2M_VHDL="$ROOT/build/phase-a/demo/m2m/M2M/vhdl"
XSIM_DIR="$ROOT/build/phase-b3/scaler_xsim"
OUT_DIR="$ROOT/build/phase-b3/scaler"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$OUT_DIR"
export TMPDIR="$XSIM_DIR"
cd "$XSIM_DIR"

echo "=== Compiling M2M ascal + avm_decrease + b3_scaler_wrapper + HyperRAM model ==="
xvhdl -2008 -work work \
    "$M2M_VHDL/av_pipeline/ascal.vhd" \
    "$M2M_VHDL/memory/avm_decrease.vhd" \
    "$ROOT/phase-b3/rtl/b3_scaler_wrapper.vhd"

xvlog -sv -work work \
    "$ROOT/phase-b3/rtl/b3_video_tap.sv" \
    "$ROOT/phase-b3/sim/hyperram_avm_model.sv" \
    "$ROOT/phase-b3/sim/b3_scaler_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

run_case() {
    local name="$1" scen="$2"
    echo "=== Running $name (scen=$scen) ==="
    nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
        -generic_top "SCENARIO=$scen" \
        work.b3_scaler_tb work.glbl -s "$name" > "$OUT_DIR/${name}_elab.log"
    nice -n 10 xsim "$name" -runall < /dev/null | tee "$OUT_DIR/${name}.log"
    grep -q "^PASS_SCALER," "$OUT_DIR/${name}.log"
}

run_case "scaler_240p_24bpp"   0
run_case "scaler_480i_24bpp"   1
run_case "scaler_480i_16bpp"   2
run_case "scaler_switch_24bpp" 3

echo "ALL_B3_SCALER_PASSED"
