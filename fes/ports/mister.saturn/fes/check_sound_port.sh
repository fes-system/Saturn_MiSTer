#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Bound includes a stalled command and two subsequent read/write pairs.
set -euo pipefail
cd "$(dirname "$0")"
proof='read_verilog -formal -sv boot_sound_port.sv test_sound_port.sv
prep -top test_sound_port -flatten
async2sync
chformal -lower
opt
'
sat='sat -seq 8 -set-assumes -set-def-inputs -set-init-def -set reset 0 -set-at 1 reset 1'
proof+="$sat -verify -prove-asserts"$'\n'
for i in {0..5}; do
    proof+="$sat -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$proof"
echo "PASS: six-cycle sound RAM bus safety, alternating grants and six reachable witnesses"
