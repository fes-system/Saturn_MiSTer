#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
proof='read_verilog -sv -formal boot_cd.sv test_cd_front.sv
prep -top test_cd_front -flatten
async2sync
chformal -lower
opt
'
sat='sat -seq 9 -set-init-def -set-def-inputs -set-at 1 reset 1'
proof+="$sat -verify -prove-asserts"$'\n'
for i in {0..5}; do
    proof+="$sat -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$proof"
echo "PASS: eight cycles of CD mailbox equivalence and six boundary witnesses"
