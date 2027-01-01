// SPDX-License-Identifier: GPL-3.0-or-later
// Private BIOS file supplied at runtime. No firmware data in test output.
#include "Vfes_saturn_boot_probe.h"
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    std::ifstream input(argv[1], std::ios::binary);
    std::vector<unsigned char> rom(512*1024);
    if (!input.read(reinterpret_cast<char*>(rom.data()),rom.size()) || input.peek()!=EOF) return 3;
    auto word = [&](unsigned a) { return unsigned(rom[a]) * 256 + rom[a+1]; };
    unsigned start = word(0)*65536 + word(2);
    Vfes_saturn_boot_probe cpu;
    unsigned wait = 0, pending = 0, executed = 0, reads = 0;
    for (unsigned cycle = 0; cycle < 100000; ++cycle) {
        cpu.clk = 0;
        cpu.reset = cycle < 8;
        cpu.busy = wait != 0 || cycle%13 == 4;
        cpu.word_data = word(pending);
        cpu.eval();
        if (cpu.outside) {
            std::printf("First external access at %08x (%s), %u instructions, %u ROM reads\n",
                        cpu.addr, cpu.wr ? "write" : "read", executed, reads);
            // This is the regression boundary for the eight observed Saturn
            // ROMs. An immediate trap or a stray request cannot pass it.
            return cpu.wr && cpu.addr == 0xffff8888u && executed == 1105 &&
                   reads == 1135 ? 0 : 1;
        }
        if (cpu.execute) {
            unsigned offset = cpu.pc & 0x1fffffff;
            if ((!executed && cpu.pc != start) || offset >= rom.size() ||
                (offset & 1) || word(offset) != cpu.insn) return 4;
            ++executed;
        }
        if (wait) --wait;
        if (cpu.read_word) {
            if (cpu.busy) return 5;
            pending = cpu.word_address * 2;
            if (reads < 4 && pending != reads*2) return 6;
            wait = 1 + cycle%5;
            ++reads;
        }
        cpu.clk = 1;
        cpu.eval();
    }
    std::fprintf(stderr, "Timeout after %u instructions and %u reads\n", executed, reads);
    return 7;
}
