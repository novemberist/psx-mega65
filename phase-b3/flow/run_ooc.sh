#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_DIR="$ROOT/build/phase-b2/gpu-stage"
OUT_DIR="$ROOT/build/phase-b3/ooc/b3_sdr110_bm3"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

MHZ="${MHZ:-110}"
BANK_MODE="${BANK_MODE:-3}"
mkdir -p "$OUT_DIR"

echo "=== Running Vivado B3 OOC build: MHZ=$MHZ BANK_MODE=$BANK_MODE -> $OUT_DIR ==="
(
    cd "$OUT_DIR"
    nice -n 10 vivado -mode batch -nojournal -nolog \
        -source "$ROOT/phase-b3/flow/build.tcl" \
        -tclargs "$STAGE_DIR" "$ROOT" "$OUT_DIR" "$MHZ" "$BANK_MODE" < /dev/null
    nice -n 10 vivado -mode batch -nojournal -nolog \
        -source "$ROOT/phase-b3/flow/review.tcl" \
        -tclargs "$OUT_DIR" < /dev/null
) | tee "$OUT_DIR/vivado.log"

echo "B3_OOC_DONE"
