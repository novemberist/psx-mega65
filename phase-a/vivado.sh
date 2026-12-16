#!/usr/bin/env bash
# Run a staged project in batch mode. Does not program the FPGA.
set -eo pipefail
mode=build
if [ "${1:-}" = --screen ] || [ "${1:-}" = --lanes ]; then
    mode=${1#--}
    shift
fi
if [ "$#" != 1 ]; then
    echo "Usage: $0 [--screen|--lanes] BUILD_DIRECTORY" >&2
    exit 2
fi
project=$(cd "$(dirname "$0")/.." && pwd)
stage=$(cd "$1" && pwd)
cd "$stage"
if [ "$mode" = screen ]; then
    test -s variants.txt
    test ! -e build.log
else
    target=$(python3 -B - "$project" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, str(Path(sys.argv[1]) / "phase-a"))
from check_project import check_stage
print(check_stage(Path.cwd())["target"])
PY
)
fi
if [ -n "$VIVADO_SETTINGS" ]; then
    source "$VIVADO_SETTINGS"
elif ! command -v vivado >/dev/null; then
    for settings in "$HOME"/Downloads/AMD/2026.2/Vivado/settings64.sh \
                    "$HOME"/Downloads/AMD/Vivado/2026.2/settings64.sh \
                    "$HOME"/AMD/2026.2/Vivado/settings64.sh \
                    /opt/AMD/2026.2/Vivado/settings64.sh \
                    /opt/Xilinx/Vivado/2022.2/settings64.sh; do
        if [ -f "$settings" ]; then
            source "$settings"
            break
        fi
    done
fi
if ! command -v vivado >/dev/null; then
    echo "Vivado not found. Set VIVADO_SETTINGS to an installed settings64.sh." >&2
    exit 2
fi
# On Fedora 45 the launcher does not select AMD's bundled ncurses 5 ABI.
# Limit this fallback to the current process and its Vivado child runs.
compat="${XILINX_VIVADO:-}/lib/lnx64.o/Rhel/10"
if [ -n "${XILINX_VIVADO:-}" ] && grep -qsx 'ID=fedora' /etc/os-release && \
   [ ! -e /usr/lib64/libncurses.so.5 ] && [ -f "$compat/libncurses.so.5" ]; then
    export LD_LIBRARY_PATH="$compat${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
if [ "$mode" = lanes ]; then
    test "$target" = probe
    test -s reports/timing.tsv
    mkdir lanes
    cd lanes
    export TMPDIR="$PWD"
    nice -n 15 vivado -mode batch -notrace -source "$project/phase-a/board/lanes.tcl" \
        -tclargs "$stage" 2>&1 | tee inspect.log
    test -s provenance.tsv
    exit
fi
if [ -e reports ]; then
    echo "This stage has already been used. Prepare a fresh --out directory." >&2
    exit 2
fi
mkdir -p tmp
export TMPDIR="$stage/tmp"
if [ "$mode" = screen ]; then
    nice -n 15 vivado -mode batch -notrace -source "$project/phase-a/board/screen.tcl" 2>&1 | tee build.log
    python3 -B "$project/phase-a/screen.py" collect .
    exit
fi
# Prefer the desktop over batch synthesis when the machine is busy.
nice -n 10 vivado -mode batch -source build.tcl -tclargs "$target" 2>&1 | tee build.log
# Tcl startup errors can return status 0 before the project has been opened.
if grep -q '^application-specific initialization failed:' build.log; then
    exit 1
fi
test -s "$target.bit"
sha256sum -c reports/bitstream.sha256
