// SPDX-License-Identifier: GPL-3.0-or-later
// Boot a small original program, assert an interrupt after STOP and
// exercise an in-flight sound RAM read across an SMPC CPU stop.
#include "Vfes_saturn_boot_audio.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <initializer_list>
#include <vector>

int main() {
    Vfes_saturn_boot_audio a;
    std::vector<uint16_t> memory(0x40000,0);
    auto words=[&](unsigned address, std::initializer_list<uint16_t> values) {
        for(auto v:values) { memory.at(address/2)=v; address+=2; }
    };
    words(0,{0,0x1000,0,0x200});
    words(27*4,{0,0x300});
    words(0x200,{
        0x33fc,0x1234,0,0x0700,   // move.w #$1234,$700.l
        0x13fc,0x005a,0,0x0701,   // move.b #$5a,$701.l
        0x13fc,0x00a5,0x10,0x0400,// move.b #$a5,$100400.l
        0x4af9,0,0x0701,          // tas $701.l
        0x4e72,0x2000,            // stop with interrupts enabled
        0x60fa
    });
    words(0x300,{0x33fc,0xcafe,0,0x0702,0x4e73});
    unsigned samples=0;
    auto edge=[&] {
        a.clk=0;
        a.eval();
        samples+=a.sample;
        a.clk=1;
        a.eval();
    };
    a.stopped=a.reset=1;
    a.level=a.done=a.rdata=0;
    edge();
    a.reset=0;
    unsigned count=0, stores=0, io=0, delay=0, pending=0, discarded=0;
    bool write=false;
    unsigned datum=0, lanes=0;
    unsigned ram_word=0;
    bool ram_store=false;
    for(unsigned cycle=0;cycle<100000;cycle++) {
        a.stopped=cycle<10;
        if (cycle==8000) a.level=3;
        if (cycle==16000) a.level=0;
        if (cycle==7000) assert(memory[0x380]==0x12da && memory[0x381]==0 && io==1);
        assert(!a.halted);
        a.done=0;
        assert(bool(a.ram_request)==(a.request && a.addr<memory.size()));
        if (a.ram_request) {
            ram_word=a.addr;
            ram_store=a.wr;
        }
        assert(a.ram_address==ram_word && bool(a.ram_write)==ram_store);
        if (a.request) {
            if (!delay) {
                pending=a.addr;
                write=a.wr;
                datum=a.wdata;
                lanes=a.lanes;
                delay=++count%13+3;
            }
            if (count==1) {
                // Restart before the old read returns. It must not be
                // acknowledged as the first vector of the new CPU.
                if (delay==3) { a.stopped=1; ++discarded; }
            }
            assert(pending==a.addr && lanes==a.lanes && write==bool(a.wr) && datum==a.wdata);
            assert(lanes!=0);
            if (!--delay) {
                a.done=1;
                if (pending==0x100400/2) {
                    assert(write && lanes==2 && (datum>>8)==0xa5);
                    ++io;
                } else if (write) {
                    if (lanes&2) memory.at(pending)=(memory[pending]&0xff)|(datum&0xff00);
                    if (lanes&1) memory.at(pending)=(memory[pending]&0xff00)|(datum&0xff);
                    if (pending==0x380) ++stores;
                    if (pending==0x381) a.level=0;
                } else {
                    a.rdata=count==1 ? 0xdead : memory.at(pending);
                }
            }
        } else assert(!delay);
        edge();
        assert(samples==(uint64_t(cycle+1)*44100)/26846591);
    }
    assert(io==1 && stores==3 && discarded==1 && !a.halted);
    assert(memory[0x380]==0x12da && memory[0x381]==0xcafe);
    puts("PASS: MC68EC000 byte strobes, TAS, stalled reset, autovector, sample rate");
}
