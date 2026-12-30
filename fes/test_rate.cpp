// SPDX-License-Identifier: GPL-3.0-or-later
// Build with verilator --cc --exe --build --top fes_saturn_rate -GRATE=<hz>
// under the FES Verilator lease. The test stops the source at irregular times.
#include "Vfes_saturn_rate.h"
#include <cstdint>
#include <cstdio>
#include <initializer_list>

int main() {
    Vfes_saturn_rate dut;
    std::uint64_t credit = 0;
    for (unsigned source : {53748200u, 57272800u, 53375000u, 56875000u, 45158400u}) {
        dut.source_hz = source;
        for (unsigned cycle = 0; cycle < 100003; ++cycle) {
            dut.tick = (cycle % 11 != 3 && cycle % 7 != 2);
            dut.clk = 0;
            dut.eval();
            if (dut.tick) credit += TEST_RATE;
            bool expected = dut.tick && credit >= source;
            if (expected) credit -= source;
            if (dut.enable != expected) {
                std::fprintf(stderr, "rate %u input %u cycle %u mismatch\n", TEST_RATE, source, cycle);
                return 1;
            }
            dut.clk = 1;
            dut.eval();
        }
    }
    std::printf("PASS rate %u\n", TEST_RATE);
}
