#!/usr/bin/env bash
# Usage: build_cd.sh /path/to/PSX_MiSTer /empty/build/directory
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "$1")
rtl="$source_dir/rtl"
sim="$source_dir/sim/system/src/mem"
mkdir -p "$2"
cd "$2"
mkdir -p mem psx
PYTHONPATH="$base/.." python3 -B "$base/make_cd_vector.py"

# Omit debug file writes and simulation-only rewriting of absolute frame offsets.
for unit in cd_top cd_xa; do
  sed '/-- synthesis translate_off/,/-- synthesis translate_on/d' "$rtl/$unit.vhd" >"$unit.vhd"
done
# This savestate register is signed on restore and can be negative before reset.
sed -i 's/to_unsigned(positionInIndex, 20)/to_signed(positionInIndex, 20)/' cd_top.vhd
args=(--std=08 -frelaxed -Pmem -Ppsx)
ghdl -a "${args[@]}" --work=mem --workdir=mem "$sim"/dpram.vhd \
  "$rtl"/{SyncRam,SyncFifo,SyncFifoFallThrough}.vhd
ghdl -a "${args[@]}" --work=psx --workdir=psx "$sim"/dpram.vhd \
  "$rtl"/cd_xa_zigzag.vhd cd_xa.vhd cd_top.vhd
ghdl -a "${args[@]}" "$base/cd_probe.vhd"
ghdl -e "${args[@]}" cd_probe
for audio in false true; do
  ./cd_probe -gplay_audio=$audio --ieee-asserts=disable --assert-level=error 2>&1 | tee "cd-$audio.log"
done
sed -E 's#^/.*/cd_probe.vhd:#cd_probe.vhd:#' cd-false.log cd-true.log >cd-probe.log
