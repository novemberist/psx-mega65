#!/usr/bin/env bash
# Check the fixed R6 first-read vector and a deliberate one-beat-late path.
# An optional second RTL file can be the original uncorrected staged controller.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PWD/build/phase-a/oss-cad-suite/bin:$PATH"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source_rtl=phase-a/rtl/u44_controller.sv
if (( $# == 0 )); then
    sed 's/assign rdata = read_payload;/assign rdata = {sample, assembly};/' \
        "$source_rtl" > "$work/late.sv"
    previous="$work/late.sv"
else
    previous=$1
fi
echo "one_beat_late,assume_bus_retains_d3,completion_clocks,word_hex"
for late in 0 1; do
    rtl=$source_rtl
    if (( late )); then rtl=$previous; fi
    iverilog -g2012 -s alignment_tb -o "$work/check" "$rtl" phase-a/sim/alignment_tb.sv
    for retain in 0 1; do
        result=$(vvp "$work/check" "+late=$late" "+retain=$retain") || {
            printf '%s\n' "$result" >&2
            exit 1
        }
        grep '^ALIGN,' <<< "$result" | cut -d, -f2-
    done
done
