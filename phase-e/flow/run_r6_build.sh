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

exec 9> "$STAGE_ROOT/.build.lock"
if ! flock -n 9; then
    echo "ERROR: another Phase E build is running in $STAGE_ROOT" >&2
    exit 1
fi

# A failed or interrupted build must never leave an older result that looks current. The previous
# checkpoint is kept under a name that no later step picks up.
rm -f "$REPORTS_DIR/done.txt" "$REPORTS_DIR/build_id.txt" "$VDO_DIR/build_ok.txt" "$VDO_DIR/mega65_r6_routed.dcp.sha256"
if [[ -f "$VDO_DIR/mega65_r6_routed.dcp" ]]; then
    mv -f "$VDO_DIR/mega65_r6_routed.dcp" "$VDO_DIR/mega65_r6_routed.previous.dcp"
fi

VIVADO_VERSION="$(vivado -version | head -n 1)"

hash_ooc_inputs() {
    {
        printf '%s\n' "$VIVADO_VERSION"
        sha256sum "$ROOT/phase-d/rtl/d_psx_core.vhd" "$ROOT/phase-e/flow/synth_psx.tcl"
        find "$STAGE_ROOT/psx-stage/inputs" -type f -print0 | sort -z | xargs -0 sha256sum
    } | sha256sum | awk '{print $1}'
}

hash_all_inputs() {
    {
        hash_ooc_inputs
        find "$ROOT"/phase-*/rtl "$ROOT/phase-e/flow" "$STAGE_ROOT/m2m-stage/CORE" "$STAGE_ROOT/m2m-stage/M2M" \
            -type f \( -name '*.sv' -o -name '*.v' -o -name '*.vhd' -o -name '*.hex' -o -name '*.xdc' \
                       -o -name '*.tcl' -o -name '*.rom' \) -not -path '*/CORE-R6.runs/*' -print0 \
            | sort -z | xargs -0 sha256sum
    } | sha256sum | awk '{print $1}'
}

echo "=== Step 1: Staging Phase E M2M R6 tree + PSX core ==="
python3 "$ROOT/phase-e/flow/stage_m2m.py"

echo "=== Step 2: OOC synthesis of d_psx_core (IS_SIMU=0) ==="
OOC_HASH_FILE="$OOC_DIR/d_psx_core_ooc.sha256"
CUR_OOC_HASH="$(hash_ooc_inputs)"
BUILD_HASH="$(hash_all_inputs)"

if [[ "${SKIP_PSX_SYNTH:-0}" != "1" || ! -f "$OOC_DIR/d_psx_core_ooc.dcp" || ! -f "$OOC_HASH_FILE" || "$(cat "$OOC_HASH_FILE")" != "$CUR_OOC_HASH" ]]; then
    if [[ "${SKIP_PSX_SYNTH:-0}" == "1" && -f "$OOC_DIR/d_psx_core_ooc.dcp" ]]; then
        echo "OOC inputs changed (or hash missing); rebuilding $OOC_DIR/d_psx_core_ooc.dcp"
    fi
    rm -f "$OOC_HASH_FILE"
    (
        cd "$OOC_DIR"
        nice -n 10 vivado -mode batch -nojournal -nolog \
            -source "$ROOT/phase-e/flow/synth_psx.tcl" \
            -tclargs "$STAGE_ROOT/psx-stage" "$ROOT" "$OOC_DIR" < /dev/null
    ) | tee "$VDO_DIR/synth_psx.log"
    if [[ "$(hash_ooc_inputs)" != "$CUR_OOC_HASH" ]]; then
        echo "ERROR: OOC inputs changed during synthesis; not recording a hash for this checkpoint" >&2
        exit 1
    fi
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

if [[ "$(hash_all_inputs)" != "$BUILD_HASH" ]]; then
    echo "ERROR: sources changed while the build was running; result discarded" >&2
    exit 1
fi

# Only now is the checkpoint complete, reviewed and tied to its sources
(cd "$VDO_DIR" && sha256sum mega65_r6_routed.dcp > mega65_r6_routed.dcp.sha256)
{
    echo "inputs_sha256=$BUILD_HASH"
    echo "ooc_sha256=$CUR_OOC_HASH"
    echo "rom_sha256=$(sha256sum "$STAGE_ROOT/m2m-stage/CORE/m2m-rom/m2m-rom.rom" | awk '{print $1}')"
    echo "routed_dcp_sha256=$(awk '{print $1}' "$VDO_DIR/mega65_r6_routed.dcp.sha256")"
    echo "vivado=$VIVADO_VERSION"
} > "$REPORTS_DIR/build_id.txt"
mv "$VDO_DIR/build_ok.txt" "$REPORTS_DIR/done.txt"

echo "E_R6_BUILD_DONE"
