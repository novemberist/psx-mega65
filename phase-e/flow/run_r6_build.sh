#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE_ROOT="$ROOT/build/phase-e"
OOC_DIR="$STAGE_ROOT/ooc"
REPORTS_DIR="$ROOT/results/phase-e/vivado/e_r6_sdr110_bm3"
VDO_DIR="$STAGE_ROOT/vivado"

source "$ROOT/phase-b1/flow/environment.sh"
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [[ ! -e /usr/lib64/libncurses.so.5 && -f "$compat/libncurses.so.5" ]]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

mkdir -p "$STAGE_ROOT" "$OOC_DIR" "$REPORTS_DIR" "$VDO_DIR"

echo "=== Step 1: Staging Phase E M2M R6 tree + PSX core ==="
python3 "$ROOT/phase-e/flow/stage_m2m.py"

echo "=== Step 2: OOC synthesis of d_psx_core (IS_SIMU=0) ==="
OOC_HASH_FILE="$OOC_DIR/d_psx_core_ooc.sha256"
CUR_OOC_HASH="$({
    sha256sum \
        "$ROOT/phase-d/rtl/d_psx_core.vhd" \
        "$ROOT/phase-e/flow/synth_psx.tcl" \
        "$ROOT/phase-e/flow/stage_m2m.py"
    find "$STAGE_ROOT/psx-stage/inputs" -type f | sort | xargs sha256sum
} | sha256sum | awk '{print $1}')"

if [[ "${SKIP_PSX_SYNTH:-0}" != "1" || ! -f "$OOC_DIR/d_psx_core_ooc.dcp" || ! -f "$OOC_HASH_FILE" || "$(cat "$OOC_HASH_FILE")" != "$CUR_OOC_HASH" ]]; then
    if [[ "${SKIP_PSX_SYNTH:-0}" == "1" && -f "$OOC_DIR/d_psx_core_ooc.dcp" ]]; then
        echo "OOC inputs changed (or hash missing); rebuilding $OOC_DIR/d_psx_core_ooc.dcp"
    fi
    (
        cd "$OOC_DIR"
        nice -n 10 vivado -mode batch -nojournal -nolog \
            -source "$ROOT/phase-e/flow/synth_psx.tcl" \
            -tclargs "$STAGE_ROOT/psx-stage" "$ROOT" "$OOC_DIR" < /dev/null
    ) | tee "$VDO_DIR/synth_psx.log"
    printf '%s\n' "$CUR_OOC_HASH" > "$OOC_HASH_FILE"
else
    echo "Reusing verified $OOC_DIR/d_psx_core_ooc.dcp (sha256=${CUR_OOC_HASH:0:12})"
fi

echo "=== Step 3: Full-chip Vivado 2026.2 synthesis & P&R (mega65_r6) ==="
nice -n 10 vivado -mode batch -nojournal -nolog \
    -source "$ROOT/phase-e/flow/build_r6.tcl" \
    -tclargs "$STAGE_ROOT" "$ROOT" "$REPORTS_DIR" < /dev/null \
    | tee "$VDO_DIR/vivado.log"

echo "=== Step 4: Post-route timing & U44 I/O closure review ==="
nice -n 10 vivado -mode batch -nojournal -nolog \
    -source "$ROOT/phase-e/flow/review.tcl" \
    -tclargs "$VDO_DIR/mega65_r6_routed.dcp" "$REPORTS_DIR" < /dev/null \
    | tee "$VDO_DIR/review.log"

echo "E_R6_BUILD_DONE"
