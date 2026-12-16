#!/usr/bin/env bash
# Usage: build_pad.sh /path/to/PSX_MiSTer /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?PSX_MiSTer directory required}")
mkdir -p "${2:?Build directory required}"
cd "$2"
ghdl -a --std=08 "$source_dir"/rtl/{pJoypad,joypad_pad}.vhd "$base/pad_probe.vhd"
ghdl -e --std=08 pad_probe
./pad_probe --assert-level=error --ieee-asserts=disable-at-0 2>&1 |
  sed -E 's#^/.*/pad_probe.vhd:#pad_probe.vhd:#' | tee pad-probe.log
