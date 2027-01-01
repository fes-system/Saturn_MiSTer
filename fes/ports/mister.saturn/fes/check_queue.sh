#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
proof='read_verilog -sv -formal boot_audio_queue.sv test_queue.sv
prep -top test_queue -flatten
async2sync
chformal -cover -remove
chformal -lower
memory_map
opt
'
sat='sat -seq 16 -set-assumes -set-at 1 reset 1'
proof+="$sat -verify -prove-asserts"$'\n'
for i in {0..5}; do
    proof+="$sat -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$proof"
echo "PASS: fifteen cycles of stereo deadlines and six reachability checks"

# Check the stereo words themselves for unbounded runs.
proof="read_verilog -sv -formal boot_audio_queue.sv test_queue.sv
"
for signal in due used head tail primed previous; do
    proof+="setattr -set keep 1 fes_saturn_boot_audio_queue/w:$signal
"
done
proof+="prep -top test_order -flatten
async2sync
chformal -lower
memory_map
cd test_order
select -assert-count 10 t:\$anyseq
delete t:\$anyseq
"
for signal in due used head tail primed previous 0 1 2 3; do
    probe=probe_$signal
    case "$signal" in
        [0-3]) node="dut.pairs[$signal]" ;;
        *) node="dut.$signal" ;;
    esac
    proof+="select -assert-count 1 w:$probe
select -assert-count 1 w:$node
connect -set $probe $node
"
done
proof+="cd ..
opt_clean
select -assert-none t:\$anyseq
check -assert
sat -seq 2 -set-assumes -set-at 1 reset 1 -tempinduct -maxsteps 6 -verify -prove-asserts
"
yosys -q -p "$proof"
echo 'PASS: arbitrary stereo pair order, deadlines and sticky underrun by induction'
