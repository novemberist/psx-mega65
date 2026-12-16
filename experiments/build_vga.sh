#!/usr/bin/env bash
# Usage: build_vga.sh /path/to/MiSTer2MEGA65 /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?MiSTer2MEGA65 checkout required}")
dir="$source_dir/M2M/vhdl/controllers/MiSTer"
mkdir -p "${2:?Build directory required}"
cd "$2"
# Move a declaration above its first reference for Icarus elaboration.
sed -e '/^reg .*hbo;/d' -e '/^reg req_line_reset;/i reg [8:0] hbo;' \
  "$dir/scandoubler.v" >sd_video.v
iverilog -g2012 -s vga_tb -o vga "$dir"/{video_mixer.sv,hq2x.sv,video_freezer.sv} \
  sd_video.v "$base/vga_tb.sv" >vga-build.log 2>&1 || { tail -20 vga-build.log; exit 1; }
echo "width,divider,doubled,output_lines,bad_lines" >vga-probe.csv
for pair in '256 10' '320 8' '368 7' '512 5' '640 4'; do
  read -r width divider <<<"$pair"
  for mode in +doubled +raw; do
    log="vga-$width-$mode.log"
    vvp vga +width="$width" +divider="$divider" "$mode" >"$log" || { tail "$log"; exit 1; }
    sed -n 's/^SUMMARY,//p' "$log" >>vga-probe.csv
  done
done
cat vga-probe.csv
