#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
# Observe the four physical entries in pointer order. The reference
# advances only on a slot step with no simultaneous host write.
proof='read_verilog -sv boot_fm.sv
hierarchy -check -top fes_saturn_boot_fm
proc
opt
memory_map
opt_clean
select -module fes_saturn_boot_fm
select -assert-count 4 w:delayed*
'
for n in {0..3}; do
    proof+="rename delayed[$n] entry$n"$'\n'
done
proof+='expose w:enabled w:entry* w:pointer w:destination w:preserve w:slot
select -clear
read_verilog -formal -sv test_fm_delay.sv
prep -top test_slots -flatten
chformal -lower
opt
check -assert
'
sat='sat -set-def-inputs -set-at 1 reset 1'
proof+="$sat -seq 10 -verify -prove-asserts"$'\n'
for i in {0..7}; do
    proof+="$sat -seq 10 -falsify -prove reached[$i] 0"$'\n'
done
proof+="$sat -seq 2 -tempinduct -maxsteps 6 -verify -prove-asserts"
yosys -q -p "$proof"
echo 'PASS: four-slot modulation delay by induction and eight reachability checks'
