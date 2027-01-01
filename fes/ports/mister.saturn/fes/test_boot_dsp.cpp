// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_dsp.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <vector>

// The tests assemble synthetic programs from the fields in ST-097-R5.
constexpr uint32_t mvi(unsigned dst,int value) {
    return 0x80000000u | dst<<26 | (uint32_t(value)&0x1ffffff);
}
constexpr uint32_t conditional(unsigned dst,unsigned cond,int value) {
    return mvi(dst,0) | 1<<25 | cond<<19 | (uint32_t(value)&0x7ffff);
}
constexpr uint32_t small(unsigned dst,int value) { return 0x1000|dst<<8|(value&255); }
constexpr uint32_t move(unsigned dst,unsigned src) { return 0x3000|dst<<8|src; }
constexpr uint32_t alu(unsigned op) {return op<<26;}
constexpr uint32_t jump(unsigned pc,int cond=-1) {
    return 0xd0000000u | (cond<0?0u:(64u|unsigned(cond))<<19) | pc;
}
constexpr uint32_t dma(unsigned bank,unsigned param,bool out,bool indirect=false) {
    return 0xc0000000u | (out ? 1u : 2u)<<15 | unsigned(indirect)<<13 |
           unsigned(out)<<12 | bank<<8 | param;
}
constexpr uint32_t end=0xf0000000, endi=0xf8000000;

struct Bench {
    Vfes_saturn_boot_dsp t;
    unsigned interrupts=0;
    void edge() {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
        interrupts+=t.end_irq;
    }
    void reset() {
        t.reset=1;
        t.valid=t.wr=t.commit=t.reply=0;
        edge();
        t.reset=0;
        interrupts=0;
    }
    void write(unsigned port,unsigned data,bool expected=true) {
        t.valid=t.wr=t.commit=1;
        t.port=port;
        t.wdata=data;
        t.eval();
        assert(bool(t.selected)==expected);
        edge();
        t.valid=t.wr=t.commit=0;
        t.eval();
    }
    unsigned read(unsigned port) {
        t.valid=1;
        t.port=port;
        edge();
        assert(t.selected);
        auto answer=t.rdata;
        t.commit=1;
        edge();
        t.valid=t.commit=0;
        return answer;
    }
    void data(unsigned at,unsigned word) {
        write(2,at);
        write(3,word);
    }
    void expect(unsigned at,unsigned word) {
        write(2,at);
        const auto actual=read(3);
        if(actual!=word) std::fprintf(stderr,"DSP RAM %u got %08x expected %08x\n",at,actual,word);
        assert(actual==word);
    }
    void program(const std::vector<uint32_t>& code,unsigned address=0) {
        write(0,0x8000|address);
        for(auto instruction:code) write(1,instruction);
        assert((read(0)&255)==((address+code.size())&255));
        write(0,0x18000|address);
    }
    unsigned wait() {
        t.port=0;
        t.eval();
        for(unsigned n=0;n<2000 && (t.rdata&0x10000);n++) {
            edge();
            assert(!t.request && !t.fault);
        }
        assert(!(t.rdata&0x10000) && !t.busy);
        return read(0);
    }
    void transfer(unsigned address,uint32_t value,bool wr) {
        for(unsigned n=0;n<100 && !t.request;n++) edge();
        for(unsigned n=0;n<7;n++) {
            assert(!t.fault && t.busy && t.request && t.location==address);
            assert(t.store==wr && t.lanes==15);
            if(wr) assert(t.payload==value);
            t.result=~value;
            edge();
        }
        t.result=value;
        t.reply=1;
        edge();
        t.reply=0;
    }
};

int main() {
    Bench b;
    b.reset();
    assert(b.read(0)==0);
    for(unsigned i=0;i<256;i++) b.data(i,0x5aa5ff00+i);
    for(unsigned i=0;i<256;i++) b.expect(i,0x5aa5ff00+i);
    b.program({small(12,63),small(0,-1),small(0,5),endi},254);
    b.write(1,0,false);
    b.write(2,0,false);
    b.write(3,0,false);
    assert(b.wait()==0x40002 && b.interrupts==1);
    assert(b.read(0)==2);
    b.expect(63,~0u);
    b.expect(0,5);

    b.reset();
    b.data(0,7);
    b.program({(3<<17)|small(5,9),alu(5)|move(1,9),conditional(1,34,-8),
               conditional(1,2,63),alu(4)|move(2,9),end});
    assert(!(b.wait()&0x600000));
    b.expect(64,0xfffffffeu); b.expect(65,0xfffffff8u); b.expect(128,16);
    assert(!b.interrupts);

    // Every taken branch executes one delay slot. A not-taken branch
    // must not inhibit the following one. Both loop forms repeat n+1 times.
    b.reset();
    b.program({small(5,0),alu(4),jump(7,1),jump(6,33),small(0,31),small(0,57),
               small(10,3),0xe8000000u,small(0,17),small(11,11),small(10,2),
               small(2,42),0xe0000000u,small(1,28),end});
    assert((b.wait()&0x200000)!=0);
    b.expect(0,31);
    for(unsigned i=1;i<=4;i++) b.expect(i,17);
    for(unsigned i=0;i<3;i++) {
        b.expect(128+i,42);
        b.expect(64+i,28);
    }

    // Single-step, pause and resume. No port write while executing.
    b.reset();
    b.write(0,0x8000);
    b.write(1,small(3,-9)); b.write(1,small(3,-10)); b.write(1,end);
    b.write(0,0x28000);
    assert(b.wait()==1); b.expect(192,0xfffffff7u);
    b.write(0,0x10000);
    b.write(0,1<<25);
    for(unsigned i=0;i<12;i++) b.edge();
    assert(b.read(0)==0x10001);
    b.write(0,1<<26);
    assert(b.wait()==3);
    b.expect(193,0xfffffff6u);

    // A transfer starts with a count from data RAM and wraps in its
    // own bank. Both D0 waits and a polling branch run under backpressure.
    b.reset();
    constexpr unsigned src=0x06001400, dst=0x05e01200;
    b.data(64,5);
    b.program({mvi(6,src/4),mvi(7,dst/4),small(15,62),dma(3,1,false,true),
               jump(4,40),0,small(15,62),dma(3,5,true),jump(8,40),0,endi});
    for(unsigned i=0;i<5;i++) b.transfer(src+4*i,0x8db02001+i,false);
    for(unsigned i=0;i<5;i++) b.transfer(dst+4*i,0x8db02001+i,true);
    assert(b.wait()==0x4000b && b.interrupts==1);
    for(unsigned i=0;i<5;i++) b.expect(192+(62+i)%64,0x8db02001+i);
    b.reset();
    b.program({mvi(6,0),dma(3,2,false),end});
    for(unsigned i=0;i<8;i++) b.edge();
    assert(b.t.fault && !b.t.request);
    b.reset();
    assert(b.read(0)==0 && !b.t.fault);
    std::puts("PASS: DSP programming, parallel arithmetic, delay slots, loops, steps, interrupts and D0 transfers");
}
