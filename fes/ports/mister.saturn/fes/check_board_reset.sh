#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
# Keep the pin at each instance visible to catch bypasses of the controller.
proof='read_verilog -lib -sv boot_console.sv boot_video_cache.sv
read_verilog -sv boot_board.sv
hierarchy -check -top fes_saturn_board
proc
select -module fes_saturn_board
select -assert-count 2 c:console c:strips
expose -evert -sep _ c:console c:strips
expose w:cursor w:clear_done w:reset_pending
select -clear
read_verilog -formal -sv test_board_reset.sv
prep -top warm_formal -flatten
chformal -lower
opt
'
proof+='sat -seq 8 -set-def-inputs -set-at 1 reset 1 -verify -prove-asserts
sat -seq 2 -tempinduct -maxsteps 6 -set-at 1 reset 1 -set-def-inputs -verify -prove-asserts
'
for i in {0..7}; do
    proof+="sat -seq 10 -set-def-inputs -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$proof"
echo 'PASS: cold clear and console status reset by induction and eight reachability checks'
