#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
# Isolate the actual registered adapter. Replace only the CPU pins
# with arbitrary inputs and observe its acknowledge and read latch.
proof='read_verilog -sv boot_audio.sv
select -module fes_saturn_boot_audio
select -assert-count 1 c:chip
delete c:chip
expose -input w:ab w:as_n w:uds_n w:lds_n w:rw w:fc w:pins w:out w:drive
expose w:ack w:data w:discard
select -clear
read_verilog -formal -sv test_audio_bus.sv
prep -top test_audio_bus -flatten
async2sync
chformal -lower
opt
check -assert
'
sat='sat -set-def-inputs -set-at 1 reset 1'
proof+="$sat -seq 8 -verify -prove-asserts"$'\n'
for i in {0..7}; do
    proof+="$sat -seq 6 -falsify -prove reached[$i] 0"$'\n'
done
proof+="$sat -seq 2 -tempinduct -maxsteps 6 -verify -prove-asserts"
yosys -q -p "$proof"
echo 'PASS: 68000 RAM selection, stalled commands and discarded replies by induction, eight witnesses'
