// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_cd.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_cd cd;
    auto edge=[&] {
        cd.clk=0;
        cd.eval();
        cd.clk=1;
        cd.eval();
    };
    cd.reset=1;
    cd.complete=cd.tick=cd.valid=cd.events=0;
    edge();
    cd.reset=0;
    auto access=[&](unsigned slot, int value=-1, bool hit=true) {
        cd.addr=0x25890000u+slot*4;
        cd.valid=1;
        cd.wr=value>=0;
        cd.wdata=static_cast<unsigned>(value)<<16;
        cd.lanes=12;
        cd.eval();
        assert(bool(cd.selected)==hit);
        auto result=cd.rdata>>16;
        edge();
        cd.valid=0;
        return result;
    };
    assert(access(2)==0x03c1 && !cd.irq);
    assert(access(6)==0x43 && access(7)==0x4442 && access(8)==0x4c4f && access(9)==0x434b);
    access(2,0xfeff);
    assert(access(2)==0x02c1);
    access(2,0xffff);
    assert(access(2)==0x02c1); // idle flags do not self-reassert
    access(3,1);
    assert(cd.irq);
    access(2,0xfffe);
    assert(!cd.irq);
    access(6,0x0100);
    access(7,0x1234);
    access(8,0x4321);
    assert(!cd.request && access(6)==0x43);
    access(9,0x0102);
    assert(cd.request && !cd.irq && cd.parameters==0x0100123443210102ULL);
    access(6,0xabcd,false);
    assert(cd.parameters==0x0100123443210102ULL);
    cd.complete=1;
    cd.result=0x0700000200000000ULL;
    edge();
    assert(cd.request && access(9)==0x434b);
    cd.tick=1;
    cd.events=4;
    access(2,0);
    cd.events=0;
    assert(!cd.request && cd.irq && access(2)==5 && access(6)==0x0700 && access(7)==2);
    access(2,4);
    assert(!cd.irq && access(2)==4);
    access(4,-1,false);
    cd.lanes=3;
    cd.addr=0x25890018;
    cd.valid=1;
    cd.eval();
    assert(!cd.selected);
    cd.reset=1;
    edge();
    assert(!cd.irq && !cd.request);
    // Keep an unread power-up or command reply through multiple full
    // communication cycles. The no-disc status must first appear exactly
    // on a free boundary, and SCDQ must win over a simultaneous clear.
    constexpr unsigned period=447443;
    auto advance=[&](unsigned n) { while(n--) edge(); };
    cd.valid=cd.reset=cd.complete=0;
    cd.report=0x07ffffffffffffffULL;
    advance(2*period);
    assert(access(6)==0x43 && access(9)==0x434b);
    access(3,0x400);
    cd.tick=0;
    advance(23);
    cd.tick=1;
    advance(period-4);
    assert(!cd.irq);
    access(2,0);
    assert(cd.irq && access(2)==0x400 && access(6)==0x27ff);
    assert(access(7)==0xffff && access(8)==0xffff && access(9)==0xffff);
    access(2,0xfbff);
    advance(period-7);
    access(6,0x0100); // begins on a boundary
    assert(!cd.irq && !cd.request);
    advance(period);
    assert(!cd.irq);
    access(9,0);
    advance(period);
    assert(!cd.irq && cd.request);
    cd.complete=1;
    edge();
    advance(2*period);
    assert(!cd.irq && !cd.request && access(6)==0x0700);
    assert(access(7)==2 && access(8)==0 && access(9)==0);
    advance(period-7);
    assert(!cd.irq);
    edge();
    assert(cd.irq && access(2)==0x401 && access(6)==0x27ff);
    std::puts("PASS: CD identifier, mailbox isolation, backpressure, W0C and periodic no-disc reports");
}
