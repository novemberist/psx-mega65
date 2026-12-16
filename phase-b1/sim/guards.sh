#!/usr/bin/env bash
# Small checks without a Vivado installation.
set -euo pipefail
base=$(cd "$(dirname "$0")/.." && pwd)
mkdir "${1:?Provide a new scratch directory}"
cd "$1"
iverilog -g2012 -s guard_tb -o guard "$base/rtl/clocks.sv" "$base/sim/guard_tb.sv"
vvp guard | tee guard.log
grep -qx 'PASS,supervisor' guard.log
z3 -version >solver.txt
z3 -smt2 "$base/sim/invariants.smt2" | tee model.log
diff -u - model.log <<'EXPECTED'
span_range_and_permutations
unsat
cover_span_limit
sat
fifo_pointer_and_count_step
unsat
fifo_valid_reads_cannot_collide
unsat
cover_hidden_overlap
sat
cover_pop_from_full
sat
EXPECTED
