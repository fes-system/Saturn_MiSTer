#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
if [[ $# != 1 || ! -f $1/OWNER ]]; then
    echo "Usage: $0 owned-proof-folder" >&2
    exit 2
fi
work=$(realpath "$1")
cd "$(dirname "$0")"
yosys -q -p "read_verilog -sv -formal boot_dma.sv boot_dsp.sv boot_control.sv test_dsp_front.sv
prep -top test_dsp_front -flatten
async2sync
dffunmap
write_smt2 -wires \"$work/dsp.smt2\""
yosys-smtbmc --noprogress -s z3 -t 9 -c "$work/dsp.smt2"
yosys-smtbmc --noprogress -s z3 -t 9 "$work/dsp.smt2"
echo "PASS: eight cycles of DSP host transactions and six reachability checks"
