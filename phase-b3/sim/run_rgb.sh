#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_IN="$ROOT/build/phase-b2/gpu-stage/inputs"
XSIM_DIR="$ROOT/build/phase-b3/rgb_xsim"
OUT_DIR="$ROOT/build/phase-b3/rgb"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

rm -rf "$XSIM_DIR"
mkdir -p "$XSIM_DIR" "$OUT_DIR"
export TMPDIR="$XSIM_DIR"
cd "$XSIM_DIR"

echo "=== Compiling GPU VHDL + B2 SDRAM subsystem + b3_video_tap ==="
xvhdl -work mem "$STAGE_IN/rtl/memories.vhd"
xvhdl -2008 -work mem "$STAGE_IN/rtl/fifos.vhd"
while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    [[ -z "$item" ]] && continue
    xvhdl -2008 -work work "$STAGE_IN/$item"
done < "$STAGE_IN/psx.lst"

xvlog -sv -work work \
    "$ROOT/phase-b2/rtl/b2_async_fifo.sv" \
    "$ROOT/phase-b2/rtl/b2_vram_bridge.sv" \
    "$ROOT/phase-b2/rtl/b2_arbiter.sv" \
    "$ROOT/phase-b2/rtl/b2_cpu_load.sv" \
    "$ROOT/phase-a/rtl/u44_controller.sv" \
    "$ROOT/phase-b2/sim/vram_ideal.sv" \
    "$ROOT/phase-b2/sim/sdram_model.sv" \
    "$ROOT/phase-b3/rtl/b3_video_tap.sv" \
    "$ROOT/phase-b3/sim/b3_rgb_tb.sv"
xvlog -work work "$XILINX_VIVADO/data/verilog/src/glbl.v"

run_case() {
    local name="$1" ideal="$2" scen="$3" cpu="$4"
    echo "=== Running $name (ideal=$ideal scen=$scen cpu=$cpu) ==="
    nice -n 10 xelab -mt off -L unisims_ver -L unimacro_ver -L secureip \
        -generic_top "MHZ=110" -generic_top "BANK_MODE=3" \
        -generic_top "SCENARIO=$scen" -generic_top "CPU_RATE=$cpu" \
        -generic_top "USE_IDEAL=$ideal" \
        work.b3_rgb_tb work.glbl -s "$name" > "$OUT_DIR/${name}_elab.log"
    nice -n 10 xsim "$name" -runall < /dev/null | tee "$OUT_DIR/${name}.log"
    grep -q "^PASS_RGB," "$OUT_DIR/${name}.log"
}

run_case "golden_240p"   1 0 0
run_case "sdram_240p"    0 0 1
run_case "golden_480i"   1 1 0
run_case "sdram_480i"    0 1 2
run_case "sdram_switch"  0 2 2

python3 - <<'PY' "$OUT_DIR"
from pathlib import Path
import re
import sys

out = Path(sys.argv[1])
def pass_kv(name):
    txt = (out / f"{name}.log").read_text()
    m = re.search(r"^PASS_RGB,(.*)$", txt, re.M)
    if not m:
        raise SystemExit(f"Missing PASS_RGB in {name}")
    return dict(item.split("=", 1) for item in m.group(1).split(","))

g240 = pass_kv("golden_240p")
s240 = pass_kv("sdram_240p")
if g240["crc"] != s240["crc"]:
    raise SystemExit(f"240p CRC mismatch: {g240} vs {s240}")

g480 = pass_kv("golden_480i")
s480 = pass_kv("sdram_480i")
if g480["crc_even"] != s480["crc_even"] or g480["crc_odd"] != s480["crc_odd"]:
    raise SystemExit(f"480i CRC mismatch: {g480} vs {s480}")

sw = pass_kv("sdram_switch")
if sw["crc"] != g240["crc"]:
    raise SystemExit(f"Mode-switch CRC mismatch: {sw['crc']} != {g240['crc']}")

print("MATCH_240P:", s240)
print("MATCH_480I:", s480)
print("MATCH_SWITCH:", sw)
print("ALL_B3_RGB_PASSED")
PY
