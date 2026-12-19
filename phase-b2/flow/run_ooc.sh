#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_DIR="$ROOT/build/phase-b2/gpu-stage"
OOC_ROOT="$ROOT/build/phase-b2/ooc"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

BANK_MODE="${BANK_MODE:-3}"
RATES=("$@")
if [[ ${#RATES[@]} -eq 0 ]]; then
    RATES=(100 110)
fi

for MHZ in "${RATES[@]}"; do
    OUT_DIR="$OOC_ROOT/sdr${MHZ}_bm${BANK_MODE}"
    mkdir -p "$OUT_DIR"
    echo "=== Running Vivado OOC build: MHZ=$MHZ BANK_MODE=$BANK_MODE -> $OUT_DIR ==="
    (
        cd "$OUT_DIR"
        nice -n 10 vivado -mode batch -nojournal -nolog \
            -source "$ROOT/phase-b2/flow/build.tcl" \
            -tclargs "$STAGE_DIR" "$ROOT" "$OUT_DIR" "$MHZ" "$BANK_MODE" < /dev/null
    ) | tee "$OUT_DIR/vivado.log"
done

echo "OOC_BUILDS_DONE"
