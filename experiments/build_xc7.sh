#!/usr/bin/env bash
# Run in a new scratch directory with GHDL, Yosys and the GHDL plugin on PATH.
# Usage: build_xc7.sh /path/to/PSX_MiSTer /new/directory [all|full|profile|buffers|import]
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
source_dir=$(realpath "${1:?PSX_MiSTer checkout required}")
mode=${3:-all}
case "$mode" in all|full|profile|buffers|import) ;; *) echo "Invalid build mode" >&2; exit 2 ;; esac
test -f "$source_dir/rtl/psx.qip"
mkdir "${2:?New build directory required}"
cd "$2"
ln -s "$source_dir" psx
mkdir work
cd work
rtl=../psx/rtl
sim=../psx/sim/system/src/mem
sed -E '/altera_mf/Id' "$rtl/spu_ram.vhd" >spu_ram.vhd
mapfile -t sources < <(awk '/VHDL_FILE/&&!/(dpram|RamMLAB).vhd/{print $(NF-1)}' "$rtl/psx.qip" |
  sed -E 's@^@../psx/rtl/@;s@../psx/rtl/(spu_ram|gpu_videoout|gpu_poly|gpu_line|gpu|mdec|joypad_pad|export).vhd@\1.vhd@g')
python3 "$base/prepare_vhdl.py"
ghdl -a --std=08 -frelaxed --work=mem dpram.vhd "$sim/RamMLAB.vhd" \
  "$rtl"/{SyncRam,SyncFifo,SyncFifoFallThrough,SyncFifoFallThroughMLAB}.vhd
ghdl -a --std=08 -frelaxed --work=psx dpram.vhd "${sources[@]}"
yosys -m ghdl -p 'ghdl --std=08 -frelaxed --work=psx psx_mister; hierarchy -check -top psx_mister; stat; write_rtlil psx.il' >import.log 2>&1
python3 "$base/make_tdp.py"
python3 "$base/make_profile.py"
if [[ $mode == full || $mode == all ]]; then
  yosys -Q -p 'read_rtlil psx.il; read_verilog -overwrite tdp.v; synth_xilinx -family xc7 -top psx_mister -noiopad -noclkbuf; check -assert; tee -o xc7-full.json stat -json -tech xilinx; stat -tech xilinx' >full.log 2>&1
  tail -40 full.log
fi
if [[ $mode == profile || $mode == all ]]; then
  yosys -Q -p 'read_rtlil psx.il; read_verilog -overwrite tdp.v; read_verilog profile.v; hierarchy -check -top profile; synth_xilinx -flatten -family xc7 -top profile -noiopad -noclkbuf; check -assert; tee -o xc7-profile.json stat -json -tech xilinx; stat -tech xilinx' >profile.log 2>&1
  tail -40 profile.log
fi
if [[ $mode == buffers || $mode == all ]]; then
  cp "$base/local_buffers.v" .
  yosys -Q -p 'read_rtlil psx.il; read_verilog -overwrite tdp.v; read_verilog profile.v local_buffers.v with_buffers.v; hierarchy -check -top with_buffers; synth_xilinx -flatten -family xc7 -top with_buffers -noiopad -noclkbuf; check -assert; tee -o xc7-buffers.json stat -json -tech xilinx; stat -tech xilinx' >buffers.log 2>&1
  tail -40 buffers.log
fi
