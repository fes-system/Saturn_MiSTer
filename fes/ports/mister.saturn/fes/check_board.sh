#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run inside the FES Verilator queue. A zero latency selects just the file
# protocol and cold clear. Positive latency proceeds through guest execution.
set -euo pipefail
if [[ $# -lt 4 || $# -gt 5 || ! -f $1/OWNER || ! -f $2 || ! -f $3/boards/de25nano/mister_shell/sys/hps_io.sv ||
      ! $4 =~ ^[0-9]+$ || ( $# == 5 && ( ( $5 != --setup && $5 != --restart && $5 != --player && $5 != --reset ) || $4 == 0 ) ) ]]; then
    echo "Usage: check_board.sh OWNED_BUILD_DIRECTORY BIOS_FILE MISTEROSS_ROOT READ_CYCLES [--setup|--restart|--player|--reset]" >&2
    exit 2
fi
build=$(realpath "$1")
bios=$(realpath "$2")
shell=$(realpath "$3/boards/de25nano/mister_shell")
cd "$(dirname "$0")/.."
export CCACHE_DISABLE=1
echo '`define BUILD_DATE "000000"' > "$build/build_id.v"
mapfile -t rtl < <(awk '$3=="SYSTEMVERILOG_FILE" {print $4}' files.qip)
# Power-up values in the shared shell are deliberate. Older Verilator
# releases do not recognize this diagnostic.
flags=()
if verilator -Wno-PROCASSINIT --version >/dev/null 2>&1; then
    flags+=(-Wno-PROCASSINIT)
fi
verilator --cc --exe --build -j 2 --top test_board --Mdir "$build" \
    -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-WIDTH -Wno-CASEINCOMPLETE \
    -Wno-CASEX -Wno-UNOPTFLAT -Wno-IMPLICITSTATIC "${flags[@]}" -I"$shell" -I"$shell/sys" -I"$build" \
    "$shell/sim/models.v" "$shell/sys/hps_io.sv" "$shell/fes_mister_capture.v" \
    "${rtl[@]}" fes/test_board.sv "$PWD/fes/test_board.cpp"
if [[ ${5-} == --player ]]; then
    "$build/Vtest_board" "$bios" "$4" --reset
fi
"$build/Vtest_board" "$bios" "${@:4}"
