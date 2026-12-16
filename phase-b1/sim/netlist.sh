#!/usr/bin/env bash
# Run a generated functional netlist using only vendor-provided simulation models.
set -eo pipefail
base=$(cd "$(dirname "$0")/.." && pwd)
source "$base/flow/environment.sh"
stage=$(cd "${1:?Provide a synthesis directory}" && pwd)
flags=$(python3 -B "$base/prepare.py" --check "$stage")
read -r target standard <<< "$flags"
mkdir "${2:?Provide a new scratch directory}"
cd "$2"
export TMPDIR="$PWD"
case "$target" in
    memory)
        bench=storage
        netlist="$stage/netlist.v"
        tb="$stage/inputs/sim/storage_tb.sv"
        ;;
    gpu)
        bench=graphics
        netlist="$PWD/netlist.v"
        tb="$base/sim/graphics_tb.sv"
        cat > export.tcl <<'TCL'
set_param general.maxThreads 2
open_checkpoint [lindex $argv 0]
write_verilog -mode funcsim netlist.v
TCL
        nice -n 15 vivado -mode batch -notrace -source export.tcl -tclargs "$stage/post_synth.dcp"
        ;;
    *) echo "Use a memory or GPU stage." >&2; exit 2 ;;
esac
test -s "$netlist"
sha256sum "$stage/post_synth.dcp" "$stage/manifest.json" "$netlist" "$tb" "$base/sim/netlist.sh" \
    | sed -E 's#  .*/#  #' > inputs.sha256
xvlog "$netlist" "$XILINX_VIVADO/data/verilog/src/glbl.v"
xvlog -sv "$tb"
xelab -mt off -L unisims_ver -L unimacro_ver -L secureip "work.${bench}_tb" work.glbl -s test
xsim test -runall | tee simulation.log
grep -qx "PASS,$bench" simulation.log
if grep -iqE '^(Fatal:|Error:|.*Collision Error)' simulation.log; then exit 1; fi
