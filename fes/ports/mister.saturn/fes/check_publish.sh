#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
# Observe the actual inferred tag and data writes. Read contents are
# arbitrary, including on an invalid line. The proof checks that reset
# establishes defined control and validity bits before their first use.
proof="read_verilog -sv boot_video_cache.sv
hierarchy -check -top fes_saturn_video_cache
proc
opt
memory_collect
select -module fes_saturn_video_cache
select -assert-count 4 c:tags c:work_tags c:words c:work_words
expose -evert -sep _ c:tags c:work_tags c:words c:work_words
expose w:valid w:present w:filling w:fill_slot w:fill_tag w:short_line w:beat w:local_return
select -clear
read_verilog -formal -sv test_publish.sv
prep -top test_publish -flatten
chformal -lower
opt
"
proof+='sat -seq 2 -tempinduct -maxsteps 4 -set-at 1 reset 1 -set-def-inputs -verify -prove-asserts
'
# Use binary traces for the eight cover witnesses.
for i in {0..7}; do
    proof+="sat -seq 12 -set-at 1 reset 1 -falsify -prove witness[$i] 0"$'\n'
done
yosys -q -p "$proof"
echo 'PASS: processor and video cache publication by induction and eight reachability checks'
