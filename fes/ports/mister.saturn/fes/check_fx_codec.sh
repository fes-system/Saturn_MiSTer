#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
yosys -q -p 'read_verilog -formal -sv boot_fx_codec.sv test_fx_codec.sv
prep -top test_fx_codec -flatten
chformal -lower
memory_map
opt
sat -verify -prove-asserts'
echo "PASS: delay memory quantisation and round trips for linear and packed data"
