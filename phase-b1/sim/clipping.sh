#!/usr/bin/env bash
# Preserve the simulation failure in the original expression as a negative control.
set -eo pipefail
base=$(cd "$(dirname "$0")/.." && pwd)
source "$base/flow/environment.sh"
mkdir "${1:?Provide a new scratch directory}"
python3 -B "$base/sim/clipping.py" "${@:2}" >"$1/clipping.vhd"
cd "$1"
export TMPDIR="$PWD"
cat > build.tcl <<'TCL'
set_param general.maxThreads 2
set_param synth.maxThreads 1
create_project -in_memory -part xc7a200tfbg484-2
read_vhdl -vhdl2008 clipping.vhd
synth_design -top b1_clip -part xc7a200tfbg484-2 -mode out_of_context
write_verilog -mode funcsim netlist.v
report_utilization -file utilization.rpt
TCL
nice -n 15 vivado -mode batch -notrace -source build.tcl 2>&1 | tee build.log
test -s netlist.v
xvlog netlist.v "$XILINX_VIVADO/data/verilog/src/glbl.v"
xvlog -sv "$base/sim/clipping_tb.sv"
xelab -mt off -L unisims_ver work.clipping_tb work.glbl -s test
xsim test -runall | tee simulation.log
grep -qx 'PASS,clipping' simulation.log
if grep -iqE '^(Fatal:|Error:)' simulation.log; then exit 1; fi
