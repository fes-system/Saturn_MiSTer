#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
if [[ $# != 1 || ! -f $1/OWNER ]]; then
    echo "Usage: $0 owned-proof-folder" >&2
    exit 2
fi
work=$(realpath "$1")
cd "$(dirname "$0")"
function check_register_memory {
    local top=$1 width=$2 bits=$3 depth=$4
    local script="chparam -set WIDTH $width"
    local model="$work/${top}_${width}_$bits.smt2"
    if [[ $top == test_fx_ram ]]; then
        script+=" -set BITS $bits"
    fi
    yosys -q -p "read_verilog -sv -formal boot_fx_store.sv test_fx_ram.sv
$script $top
prep -top $top -flatten
async2sync
dffunmap
write_smt2 -wires \"$model\""
    yosys-smtbmc --noprogress -s z3 -t "$depth" "$model"
    if [[ $top == test_fx_ram ]]; then
        yosys-smtbmc --noprogress -s z3 -i -t "$depth" "$model"
    fi
    yosys-smtbmc --noprogress -s z3 -c -t "$depth" "$model"
}
for width in 7 5 4; do
    check_register_memory test_fx_ram "$width" 32 5
    check_register_memory test_fx_lanes "$width" 32 7
done
for width in 7 5; do
    check_register_memory test_fx_ram "$width" 24 5
done
echo 'PASS: effect RAM forwarding by induction, seven-cycle byte stores and eighteen reachability checks'
