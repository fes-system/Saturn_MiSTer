#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
for screen in bitmap cells2 cells3; do
    plane=()
    model=()
    if [[ $screen == bitmap ]]; then
        model=(-DBITMAP)
        observe='rename valid[0] valid0
rename valid[1] valid1
expose w:valid0 w:valid1 w:accepted w:busy w:discard'
    else
        if [[ $screen == cells3 ]]; then
            plane=(-chparam NBG3 1)
        fi
        observe='expose w:ready w:active w:discard w:pending'
    fi
    name="boot_${screen%[23]}"
    proof="read_verilog -sv $name.sv
hierarchy -check -top fes_saturn_$name ${plane[*]}
proc
opt
memory_map m:valid
opt_clean
select -module fes_saturn_$name
$observe
select -clear
read_verilog -formal -sv ${model[*]} test_raster_port.sv
prep -top raster_check -flatten
chformal -lower
opt
memory_map
opt_clean
check -assert
"
    sat='sat -set-def-inputs -set-init-def -set-at 1 reset 1'
    proof+="$sat -seq 9 -verify -prove-asserts"$'\n'
    for i in {0..7}; do
        proof+="$sat -seq 10 -falsify -prove reached[$i] 0"$'\n'
    done
    # Prove the same invariants over arbitrary binary register states.
    proof+='sat -set-at 1 reset 1 -seq 2 -tempinduct -maxsteps 6 -verify -prove-asserts'
    yosys -q -p "$proof"
done
echo 'PASS: bitmap and both tile ports drain interrupted reads by induction with 24 reachability checks'
