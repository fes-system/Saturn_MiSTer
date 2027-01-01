// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_sample_cache.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

int main() {
    Vfes_saturn_boot_sample_cache t;
    uint64_t ram[65536];
    for(uint64_t a=0;a<65536;a++) ram[a]=(a*0x0013200501034127ULL)^0xf1823065a4ec6709ULL;
    auto edge=[&] {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    };
    t.reset=1;
    t.flush=t.fetch=t.stalled=t.returned=t.write=0;
    t.write_address=t.byte_address=t.data=0;
    edge();
    t.reset=0;
    unsigned requests=0;
    auto read=[&](unsigned a) {
        t.fetch=1;
        t.byte_address=a;
        t.stalled=1;
        const unsigned word=a/8;
        const unsigned channel=(a>>1)&3;
        const uint16_t pair=ram[word]>>(16*channel);
        edge();
        if(!t.ready) {
            edge();
            ++requests;
            for(unsigned k=0;k<1+word%13;k++) {
                assert(t.request && !t.ready && t.address==0x060a0000+word);
                edge();
            }
            t.stalled=0;
            edge();
            for(unsigned k=0;k<1+a%19;k++) {
                assert(!t.request && !t.ready);
                edge();
            }
            t.data=ram[word];
            t.returned=1;
            t.eval();
        }
        assert(t.ready && t.value==uint16_t(pair<<8 | pair>>8));
        edge();
        t.returned=t.fetch=0;
        t.eval();
        assert(!t.request && !t.ready);
    };
    auto write=[&](unsigned base,unsigned word) {
        t.write=1;
        t.write_address=base+word;
        if(base==0x060a0000) ram[word]^=0x87536a3cbe146279ULL;
        edge();
        t.write=0;
    };
    for(unsigned n=0;n<8192;++n) {
        unsigned word=(n*331)&65535;
        unsigned a=word*8;
        read(a);
        unsigned first=requests;
        for(unsigned i=1;i<8;i++) read(a+i);
        write(0x060e0000,word);
        read(a+6);
        assert(requests==first);
        write(0x060a0000,word);
        read(a+6);
        assert(requests==first+1);
        // Same cache index but different full tag.
        read((word^65)*8);
        read(a);
        assert(requests==first+3);
    }
    for(unsigned phase=0;phase<4;phase++) {
        t.fetch=1;
        t.byte_address=0x1234;
        t.stalled=1;
        edge();
        if(phase) {
            edge();
            assert(t.request);
            if(phase>1) {
                t.stalled=0;
                edge();
            }
        }
        t.flush=1;
        t.returned=phase==3;
        t.data=0;
        edge();
        t.flush=t.returned=0;
        // A new client is already waiting for a different line.
        t.byte_address=0x1289;
        if(phase==1) {
            assert(t.request && t.address==0x060a0246);
            t.stalled=0;
            edge();
        }
        if(phase==1 || phase==2) {
            for(unsigned i=0;i<8;i++) edge();
            t.returned=1;
            t.eval();
            assert(!t.ready);
            edge();
            t.returned=0;
        }
        read(0x1289);
        unsigned first=requests;
        read(0x1234);
        assert(requests==first+1);
        t.flush=1;
        edge();
        t.flush=0;
    }
    // A write accepted between lookup and return makes the hit stale.
    read(0x456);
    t.fetch=1;
    edge();
    assert(t.ready);
    t.write=1;
    t.write_address=0x060a0000+0x456/8;
    t.eval();
    assert(!t.ready);
    edge();
    assert(t.request);
    std::puts("PASS: PCM lane order, 8192 write and alias cases, snoops, stalls and restart drain");
}
