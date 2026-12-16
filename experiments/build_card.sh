#!/usr/bin/env bash
# Usage: build_card.sh /path/to/PSX_MiSTer /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?PSX_MiSTer directory required}")
mkdir -p "${2:?Build directory required}"
cd "$2"
args=(--std=08 -frelaxed)
ghdl -a "${args[@]}" "$source_dir"/sim/system/src/mem/dpram.vhd \
  "$source_dir"/rtl/{memcard,joypad_mem}.vhd "$base/card_probe.vhd"
ghdl -e "${args[@]}" card_probe
./card_probe --assert-level=error --ieee-asserts=disable-at-0 2>&1 |
  sed -E 's#^/.*/card_probe.vhd:#card_probe.vhd:#' | tee card-probe.log
