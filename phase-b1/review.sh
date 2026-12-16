#!/usr/bin/env bash
# Analyze the existing routed DCP with all constraints unchanged.
set -eo pipefail
base=$(cd "$(dirname "$0")" && pwd)
stage=$(cd "${1:?Provide a routed GPU or fixture directory}" && pwd)
flags=$(python3 -B "$base/prepare.py" --check "$stage")
read -r target standard <<< "$flags"
[[ $target == gpu || $target == fixture ]] && [[ -s "$stage/reports/done.txt" ]] || exit 2
source "$base/flow/environment.sh"
mkdir -p "$(dirname "${2:?Provide a new scratch directory}")"
mkdir "$2"
cd "$2"
export TMPDIR="$PWD"
nice -n 15 vivado -mode batch -notrace -source "$base/flow/review.tcl" \
    -tclargs "$stage" "$target" 2>&1 | tee review.log
grep -qx 'PASS,endpoints' review.log
if grep -q '^ERROR:' review.log; then exit 1; fi
sha256sum "$stage/routed.dcp" "$stage/manifest.json" "$base/flow/review.tcl" "$base/review.sh" endpoints.tsv \
    | sed -E 's#  .*/#  #' > inputs.sha256
