#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# A single arbitrary state is sufficient for combinational ownership.
# Reject a vacuous pass by demanding a witness for every individual device.
set -euo pipefail
cd "$(dirname "$0")"
proof='read_verilog -sv boot_system.sv boot_memory.sv boot_smpc.sv boot_cd.sv boot_vdp1.sv boot_vdp2.sv boot_fm.sv boot_fx_codec.sv boot_fx_store.sv boot_effect.sv boot_sound.sv boot_irq.sv boot_dma.sv boot_dsp.sv boot_control.sv test_decode.sv
hierarchy -check -top test_decode
proc
flatten
opt
memory_map
opt_clean
'
sat='sat -seq 1 -set-init-def -set-def-inputs -show addr -show wr -show lanes -show wdata -show owners'
proof+="$sat -verify -prove collision 0 -prove changed_decode 0"$'\n'
for n in {0..7}; do
    proof+="$sat -falsify -prove owners[$n] 0"$'\n'
done
yosys -q -p "$proof"
echo "PASS: compact address latch preserves eight reachable, disjoint SH-2 responders"
