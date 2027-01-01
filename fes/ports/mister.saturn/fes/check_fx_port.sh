#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
if [[ $# != 1 || ! -f $1/OWNER ]]; then
    echo "Usage: $0 owned-proof-folder" >&2
    exit 2
fi
work=$(realpath "$1")
cd "$(dirname "$0")"
yosys -q -p "read_verilog -sv -formal boot_sound_port.sv boot_fx_port.sv test_fx_port.sv
prep -top test_fx_port -flatten
async2sync
dffunmap
write_smt2 -wires \"$work/fx_port.smt2\""
yosys-smtbmc --noprogress -s z3 -t 11 "$work/fx_port.smt2"
yosys-smtbmc --noprogress -s z3 -t 11 -c "$work/fx_port.smt2"
echo 'PASS: shared delay RAM byte ordering, snoops, stalled commands and six reachability checks'
