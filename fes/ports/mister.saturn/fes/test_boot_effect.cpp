// SPDX-License-Identifier: GPL-3.0-or-later
// Independent arithmetic and memory checks with synthetic parameters.
#include "Vfes_saturn_boot_effect.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <initializer_list>

int main() {
    Vfes_saturn_boot_effect t;
    unsigned reads=0, stores=0, stalls=0, passes=0;
    auto edge=[&] {
        t.clk=0; t.eval();
        t.clk=1; t.eval();
        t.clk=0; t.eval();
    };
    auto reset=[&] {
        t.reset=1; t.send=t.enable=t.start=t.ready=0; t.ring=0; t.index=0;
        edge(); t.reset=0; edge(); assert(!t.active && !t.fault);
    };
    auto put=[&](unsigned index,uint32_t value,unsigned mask=15) {
        t.index=index; t.enable=mask; t.data=value; edge(); t.enable=0;
    };
    auto read=[&](unsigned index) {t.index=index; edge();return t.host_data;};
    auto op=[&](int pc,uint32_t hi,uint32_t lo) {
        put(512+2*pc,hi);
        put(513+2*pc,lo);
    };
    auto input=[&](unsigned bus,int amplitude) {
        t.bus_number=bus; t.contribution=(amplitude*16)&0xfffff;
        t.send=1; edge(); t.send=0;
    };
    auto signed22=[](uint32_t x){return int(x^0x200000)-0x200000;};
    auto run=[&](int expected=-1) {
        t.start=1; edge(); t.start=0;
        assert(t.active);
        unsigned delay=0, cycles=0;
        uint16_t data=0;
        bool held=false,write=false;
        while(t.active) {
            assert(!t.fault && cycles++<405);
            if(t.request) {
                assert(expected>=0 && t.location==unsigned(expected));
                if(!held) {
                    held=true;
                    write=t.store;
                    if(write) data=t.payload;
                    delay=(reads*13+stores*17+1)%32;
                }
                assert(t.store==write);
                if(write) assert(t.payload==data);
                if(delay) { --delay; ++stalls; }
                else {
                    if(write) ++stores;
                    else ++reads;
                    t.result=data;
                    t.ready=1;
                    held=false;
                }
            } else assert(!held);
            edge();
            t.ready=0;
        }
        assert(!t.fault && !held);
        if(expected<0) assert(cycles==272);
        ++passes;
        return unsigned(data);
    };
    // Two clock phases per step, then sixteen output slots.
    reset();
    run();
    assert(!t.left && !t.right);
    // Each bus, every return pair, both coefficient lanes. Sum two
    // contributions first and capture the prior MAC result on step 1.
    constexpr uint32_t zero=1<<17, x=1<<15, y=1<<13, ewt=1<<28;
    for(unsigned n=0;n<16;n++) {
        reset();
        const int sign=(n&1)?-1:1;
        const int level=sign*(1234+4*int(n));
        unsigned which=(n*13+33)&63;
        put(0x1c0+which/2,0x4000u<<((which&1)?0:16));
        put(n*8+5,0xe0,1);
        op(0,x|y|((32+n)<<6),zero|(which<<9));
        op(1,0,ewt|(n<<24));
        input(n,level+22); input(n,-22); input(n^1,6600);
        run();
        assert(signed22(t.left)==level/2 && signed22(t.right)==level/2);
        unsigned output=read(0x3b0+n/2)>>((n&1)?0:16);
        assert(int16_t(output)==level/2);
        for(unsigned pan:{0xfu,0x1fu}) {
            put(n*8+5,0xc0|pan,1);
            input(n,level*2);
            run();
            assert(signed22(t.left)==(pan==15?0:level/2));
            assert(signed22(t.right)==(pan==31?0:level/2));
        }
        run();
        assert(!t.left && !t.right);
    }
    // A logical TEMP row advances one place at the next sample.
    reset(); put(0x1c0,0x40000000); put(5,0xe0);
    op(0,x|y|(32<<6),zero);
    op(1,(1<<23)|(7<<16),ewt);
    input(0,2000);run();
    assert(t.left==1000 && read(0x307)==256000);
    op(0,8<<24,0);
    op(1,0,ewt);run();
    assert(t.left==1000 && t.right==1000);
    // Successive CPU byte updates must preserve all other lanes.
    put(0x308,0x012233);put(0x308,0x76abcd,2);
    assert(read(0x308)==0x01ab33);
    put(0x382,0x808123);put(0x382,0x99,1);
    assert(read(0x382)==0x808199);

    // Explicit memory round trips through a two-step MEMS load. Try
    // all ring sizes, offset carry, both MADRS halfwords, fixed table
    // addressing and linear vs packed 16-bit delay words.
    for(unsigned k=0;k<32;k++) {
        reset();
        const bool nf=k&1, fixed=k&2;
        const unsigned size=8192u<<((k>>2)&3);
        const unsigned pointer=61+(k&3);
        t.ring=(((k>>2)&3)<<7)|pointer;
        const unsigned tap=(k*11+4)%32;
        const unsigned base=k%2?65534:2;
        put(0x1e0+tap/2,base<<((tap&1)?0:16));
        put(0x1c0,0x40000000);put(5,0xe0);
        unsigned mode=(fixed?1u<<31:0)|(nf?1u<<15:0)|(tap<<2)|1;
        op(0,x|y|(32<<6),zero);
        op(1,0,(1u<<30)|mode);
        op(3,0,(1u<<29)|mode);
        op(5,x|y|(2<<6)|(1<<5)|2,zero);
        op(6,0,ewt);
        for(unsigned n=0;n<68;n++) {
            int value=(n&1)?-12000:12000;
            input(0,value);
            unsigned offset=fixed?base+1:(base+1-n)&(size-1);
            unsigned target=((pointer<<12)+offset)&0x3ffff;
            auto cell=run(target);
            if(nf) assert(int16_t(cell)==value/2);
            assert(int32_t(read(0x382)<<8)/65536==value/2);
            assert(signed22(t.left)==value/4 && signed22(t.right)==value/4);
        }
    }
    assert(reads==2176 && reads==stores && stalls>=60000);
    // Illegal phases and a second trigger while busy are sticky faults.
    reset();op(0,0,1u<<29);
    t.start=1;edge();t.start=0;edge();assert(t.fault);
    reset();t.start=1;edge();edge();assert(t.fault);
    reset();
    std::printf("PASS: %u effect passes, %u memory pairs and %u stalls, live CPU registers and independent routing\n",
                passes,reads,stalls);
}
