#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
sources="boot_video_port.sv boot_fetch.sv test_fetch.sv"
# Exercise the external port properties without any internal probes.
script="read_verilog -sv -formal $sources
prep -top test_fetch -flatten
async2sync
chformal -lower
opt
"
base='sat -seq 14 -set-assumes -set-at 1 reset 1'
script+="$base -verify -prove-asserts"$'\n'
for i in {0..7}; do
    script+="$base -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$script"

# The induction step also checks the relationship between the state of
# each arbiter and the outstanding physical transfer. Attach the eight
# observation points to the test only. The DUT has no formal ports.
script="read_verilog -sv -formal -DINDUCTIVE $sources
prep -top test_fetch -flatten
cd test_fetch
"
for signal in held locked outstanding servicing; do
    for port in audio raster; do
        probe=${port::1}${port::1}_$signal
        state=dut.${port}_port.$signal
        script+="select -assert-count 1 w:$probe
select -assert-count 1 w:$state
connect -set $probe $state
"
    done
done
script+="cd ..
async2sync
chformal -lower
opt_clean
select -assert-none t:\$anyseq
check -assert
sat -seq 2 -set-assumes -set-at 1 reset 1 -tempinduct -maxsteps 12 -verify -prove-asserts
"
yosys -q -p "$script"
echo 'PASS: shared port routing, hold, PCM priority and eight reachability checks'
