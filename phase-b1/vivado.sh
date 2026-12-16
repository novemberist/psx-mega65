#!/usr/bin/env bash
# Offline synthesis and OOC implementation. No hardware commands or bitstreams.
set -eo pipefail
base=$(cd "$(dirname "$0")" && pwd)
cd "${1:?Provide a fresh directory from prepare.py}"
flags=$(python3 -B "$base/prepare.py" --check .)
read -r target standard <<< "$flags"
if [[ -e reports || -e build.log || -e .Xil ]]; then
    echo "This stage was already used. Prepare a fresh --out directory." >&2
    exit 2
fi
source "$base/flow/environment.sh"
mkdir tmp
export TMPDIR="$PWD/tmp"
nice -n 15 vivado -mode batch -notrace -source inputs/flow/build.tcl \
    -tclargs "$target" "$standard" 2>&1 | tee build.log
test -s reports/done.txt
if grep -qE '^(application-specific initialization failed:|ERROR:)' build.log; then
    exit 1
fi
python3 -B "$base/prepare.py" --check .
