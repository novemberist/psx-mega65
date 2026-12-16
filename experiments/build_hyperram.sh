#!/usr/bin/env bash
# Usage: build_hyperram.sh /path/to/MiSTer2MEGA65 /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
rtl=$(realpath "$1/M2M/vhdl/controllers/hyperram")
mkdir -p "$2"
cd "$2"
ghdl -a --std=08 "$rtl"/{hyperram_errata,hyperram_config,hyperram_ctrl}.vhd "$base/hyperram_probe.vhd"
ghdl -e --std=08 hyperram_probe
for delay in 0 4 8; do
  ./hyperram_probe -grx_delay="$delay" --assert-level=error >"rx$delay.log"
done
{
  echo 'rx_delay_cycles,long_latency,write,words16,first_read_cycles,transaction_cycles,MB_s'
  awk -F'COST,' '/COST,/ { print $2 }' rx{0,4,8}.log | awk -F, '{printf "%s,%.3f\n",$0,200*$4/$6}'
} >hyperram-probe.csv
test "$(wc -l <hyperram-probe.csv)" -eq 109
