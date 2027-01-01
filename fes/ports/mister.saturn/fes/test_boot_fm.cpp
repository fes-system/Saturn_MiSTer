// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_fm.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

int main() {
    Vfes_saturn_boot_fm t;
    auto edge=[&] {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    };
    auto reset=[&] {
        t.reset=1;
        t.configure=t.number=t.inhibit=t.step=t.write=t.index=t.modulation=0;
        t.signal_in=t.payload=0;
        edge();
        t.reset=0;
        edge();
        assert(!t.result && !t.displacement && !t.busy);
    };
    reset();
    // Independently address the two preceding generations. Relative
    // offsets 28..59 use slots 36..5 positions behind the current slot.
    auto data=[](int n) {
        return n<0?0:int(int16_t(n*31981+7307));
    };
    auto read=[&](int n,int select) {
        return data(n-((select>=28 && select<60) ? 64-select :
                      select>=60 ? 128-select : 64-select));
    };
    unsigned checked=0;
    for(int n=0;n<512;n++) {
        for(int x=0;x<64;x++) {
            int y=(x*19+n)&63;
            int avg=(read(n,x)+read(n,y))>>1;
            for(int depth=0;depth<16;depth++) {
                t.modulation=(depth<<12)|(x<<6)|y;
                t.eval();
                int expected=depth<5?0:(avg>>(15-depth))%1024;
                int got=t.displacement;
                if(got>=1024) got-=2048;
                if(got!=expected)
                    std::fprintf(stderr,"slot %d sources %d %d depth %d got %d expected %d\n",
                                 n,x,y,depth,got,expected);
                assert(got==expected);
                ++checked;
            }
        }
        t.signal_in=uint16_t(data(n));
        t.step=1;
        edge();
        t.step=0;
    }
    reset();
    t.configure=t.inhibit=1;
    t.number=7;
    edge();
    t.configure=0;
    for(unsigned n=0;n<80;n++) {
        t.step=1;
        t.signal_in=n+1;
        edge();
    }
    t.step=0;
    t.index=3;
    edge();
    assert(t.result==(71u<<16));
    // A concurrent CPU write retains byte masks and stalls the producer.
    t.step=1;
    t.payload=0x539def00;
    t.write=6;
    edge();
    assert(t.busy);
    t.step=t.write=0;
    edge();
    assert(t.result==0x009def00);
    t.write=9;
    t.payload=0x62000048;
    edge();
    t.write=0;
    edge();
    assert(t.result==0x629def48);
    // Keep an independent list of accepted samples. Stalls, a CPU
    // access and changes to STWINH must not retime queued writes.
    uint32_t seed=0x218761a3;
    auto next=[&] {
        seed^=seed<<13;
        seed^=seed>>17;
        seed^=seed<<5;
        return seed;
    };
    for(unsigned epoch=0;epoch<32;++epoch) {
        reset();
        unsigned accepted=0;
        uint32_t memory[32]={};
        bool inhibit[32]={};
        struct Send { uint16_t data; bool enabled; };
        Send issued[1024]={};
        for(unsigned n=0;n<1024;++n) {
            t.step=(next()%3)!=0;
            t.configure=(next()%4)==0;
            t.number=next()&31;
            t.inhibit=next()&1;
            t.signal_in=next()&65535;
            t.write=(next()%4)==0 ? next()&15 : 0;
            t.payload=next();
            t.index=next()&31;
            edge();
            assert(t.result==memory[t.index] && bool(t.busy)==bool(t.write));
            if(t.write) {
                for(int byte=0;byte<4;++byte)
                    if(t.write&(1<<byte)) {
                        const uint32_t mask=255u<<(byte*8);
                        auto& word=memory[t.index];
                        word=(word&~mask)|(t.payload&mask);
                    }
            } else if(t.step) {
                if(accepted>=4 && issued[accepted-4].enabled) {
                    unsigned dest=(accepted-4)%64, shift=(dest&1)?0:16;
                    auto& word=memory[dest/2];
                    word=(word&~(65535u<<shift))|(uint32_t(issued[accepted-4].data)<<shift);
                }
                issued[accepted]={uint16_t(t.signal_in),!inhibit[accepted%32]};
                ++accepted;
            }
            if(t.configure) inhibit[t.number]=t.inhibit;
        }
        assert(accepted>=320);
        t.write=t.step=t.configure=0;
        for(unsigned i=0;i<32;++i) {
            t.index=i;
            edge();
            assert(t.result==memory[i]);
        }
    }
    std::printf("PASS: %u modulation offsets, tag wrap, stack write inhibit and host arbitration\n",checked);
}
