// SPDX-License-Identifier: GPL-3.0-or-later
#include <initializer_list>
#include <cstdint>
#include "Vfes_saturn_boot_smpc.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_smpc sm;
    auto edge=[&] {
        sm.clk=0;
        sm.eval();
        sm.clk=1;
        sm.eval();
    };
    sm.cold_reset=sm.reset=1;
    sm.tick=0;
    sm.pad1=sm.pad2=0;
    sm.valid=0;
    sm.dot_select=0;
    sm.rtc_bcd=0x20241501174010ULL;
    sm.region=4;
    sm.rtc_valid=1;
    edge();
    sm.cold_reset=sm.reset=0;
    auto access=[&](unsigned offset, bool write=false, unsigned value=0, bool claimed=true) {
        sm.addr=0x20100000u+offset;
        sm.valid=1;
        sm.wr=write;
        unsigned shift=(offset&2)?0:16;
        sm.lanes=1u<<(shift/8);
        sm.wdata=value<<shift;
        sm.eval();
        assert(bool(sm.selected)==claimed);
        auto byte=(sm.rdata>>shift)&0xff;
        edge();
        sm.valid=0;
        return byte;
    };
    assert(access(0x75)==127 && access(0x77)==127);
    access(0x79,true,0x60);
    access(0x75,true,0x20);
    assert(access(0x79)==0x60 && access(0x75)==0x3f && access(0x77)==0x7f);
    access(0x7b,true,0x40);
    access(0x77,true,0);
    assert(access(0x77)==0x3f && access(0x75)==0x3f);
    access(0x7d,true,2);
    access(0x7f,true,1);
    assert(access(0x7d)==2 && access(0x7f)==1);
    // Both select lines are outputs on the first port. The other
    // controller keeps its own direction, latch and live contacts.
    sm.pad1=(1<<0)|(1<<4)|(1<<10)|(1<<11);
    sm.pad2=(1<<3)|(1<<5);
    access(0x7d,true,3);
    access(0x75,true,0x60);
    assert(access(0x75)==0x74);
    access(0x75,true,0x20);
    assert(access(0x75)==0x37 && access(0x77)==0x3e);
    access(0x75,true,0x40);
    assert(access(0x75)==0x5b);
    access(0x75,true,0);
    assert(access(0x75)==0x17);
    access(0x7d,true,0);
    assert(sm.reset_disabled && !access(0x63));
    access(0x1f,true,0x19);
    sm.tick=1;
    for (unsigned i=0;i<30;i++) edge();
    assert(!sm.reset_disabled && !sm.status_irq);
    assert(access(0x5f)==0x19);
    access(0x63,true,1);
    access(1,true,0);
    access(3,true,0);
    access(0x1f,true,0x10,false);
    access(1,true,1);
    access(3,true,0);
    access(0x1f,true,0x10);
    sm.tick=0;
    sm.region=12;
    sm.rtc_bcd=0;
    for(unsigned i=0;i<72;i++) assert(access(0x63)==1);
    sm.tick=1;
    for(unsigned i=0;i<63;i++) {edge();assert(!sm.status_irq);}
    edge();
    assert(sm.status_irq && access(0x63)==0);
    assert(!sm.status_irq && access(0x5f)==0x10);
    assert(access(0x21)==0x80 && access(0x23)==0x20 && access(0x2f)==0x10);
    assert(access(0x33)==4 && access(0x37)==0x40);
    auto finish=[&] {
        for(int i=0;i<63;i++) {edge();assert(!sm.status_irq);}
        edge();
        assert(sm.status_irq && access(0x63)==0);
    };
    access(1,true,1);
    access(3,true,0x3a);
    access(0x63,true,1);
    access(0x1f,true,0x10);
    finish();
    assert(access(0x61)==0x60);
    access(1,true,0x80);
    finish();
    assert(access(0x61)==0x83);
    assert(access(0x21)==0xf1 && access(0x23)==2);
    // Port 2 holds Up and B, both active low.
    assert(access(0x25)==0xee && access(0x27)==0xff && access(0x29)==0xff);
    access(1,true,0);
    access(3,true,0x0a);
    access(0x63,true,1);
    access(0x1f,true,0x10);
    finish();
    sm.pad1=sm.pad2=0;
    assert(access(0x61)==0x80 && access(0x21)==0xf1 && access(0x23)==2);
    assert(access(0x25)==0x7b && access(0x27)==0x77);
    assert(access(0x29)==0xf1 && access(0x2b)==2);
    assert(access(0x2d)==0xee && access(0x2f)==0xff);
    access(3,true,0xca);
    access(0x63,true,1);
    access(0x1f,true,0x10);
    finish();
    assert(access(0x61)==0x8c && access(0x25)==0xff && access(0x29)==0xff);
    for(unsigned cmd : {6u,7u,8u,9u}) {
        if (cmd!=7) access(0x63,true,1);
        access(0x1f,true,cmd);
        sm.tick=0;
        assert(access(0x63)==1);
        sm.tick=1;
        for(int i=0;i<30;i++) edge();
        assert(!sm.status_irq && access(0x63)==0);
        assert(sm.audio_reset==(cmd==6?0:1));
        assert(sm.cd_reset==(cmd==8?0:1));
    }
    access(0x1f,true,0x17,false);
    access(0x1f,true,0x16,false);
    access(0x0f,true,0x14,false);
    auto issue=[&](unsigned op, uint64_t bytes, unsigned count) {
        access(0x63,true,1);
        for(unsigned n=0;n<count;n++)
            access(2*n+1,true,(bytes>>(8*(count-1-n)))&255);
        access(0x1f,true,op);
    };
    auto wait_saved=[&](unsigned op,unsigned ticks) {
        sm.tick=0;
        access(1,true,0,false);
        access(0x1f,true,0x10,false);
        assert(access(0x63)==1);
        sm.tick=1;
        for(unsigned n=0;n<ticks-1;n++) {edge();assert(!sm.status_irq);}
        // The last tick still sees SF high before completion.
        assert(access(0x63)==1 && !sm.status_irq);
        assert(access(0x63)==0 && access(0x5f)==op);
    };
    auto status=[&](bool valid, uint32_t saved) {
        issue(0x10,0x0100,2);
        finish();
        assert(access(0x21)==((valid?128:0)|(sm.reset_disabled?64:0)));
        uint64_t clock=0;
        for(unsigned n=1;n<8;n++) clock=(clock<<8)|access(0x21+2*n);
        uint32_t settings=0;
        for(unsigned n=0;n<4;n++) settings=(settings<<8)|access(0x39+2*n);
        assert(settings==saved);
        return clock;
    };
    sm.reset=sm.cold_reset=1;
    sm.rtc_bcd=0x19935c31235959ULL;
    sm.rtc_valid=0;
    edge();
    sm.reset=sm.cold_reset=0;
    assert(status(false,0)==0x19935c31235959ULL);
    constexpr uint32_t saved=0x3480f110;
    issue(0x17,saved,4);
    wait_saved(0x17,40);
    assert(sm.reset_disabled && status(false,saved)==0x19935c31235959ULL);
    // Cancelling a command by resetting the console preserves the previous bytes.
    issue(0x17,0xabababab,4);
    for(unsigned n=0;n<38;n++) edge();
    sm.reset=1;
    edge();
    sm.reset=0;
    assert(status(false,saved)==0x19935c31235959ULL);
    auto advance=[&](uint64_t initial,uint64_t expected) {
        issue(0x16,initial,7);
        wait_saved(0x16,70);
        assert(status(true,saved)==initial);
        // check_boot uses 1024 clocks per second for this unit only.
        for(unsigned n=0;n<1024;n++) edge();
        // Previous INTBACK registers hold their snapshot until another request.
        assert(access(0x2f)==(initial&0xff));
        assert(status(true,saved)==expected);
    };
    advance(0x19935c31235959ULL,0x19946101000000ULL);
    advance(0x19995c31235959ULL,0x20006101000000ULL);
    advance(0x20001228235959ULL,0x20002229000000ULL);
    advance(0x20244229235959ULL,0x20245301000000ULL);
    advance(0x20266228235959ULL,0x20260301000000ULL);
    advance(0x21000228235959ULL,0x21001301000000ULL);
    advance(0x20263930235959ULL,0x20264a01000000ULL);
    advance(0x20262b01125959ULL,0x20262b01130000ULL);
    advance(0x20262b01120959ULL,0x20262b01121000ULL);
    advance(0x20262b01120909ULL,0x20262b01120910ULL);
    sm.reset=1;
    edge();
    sm.reset=0;
    assert(status(true,saved)==0x20262b01120910ULL);
    sm.cold_reset=sm.reset=1;
    edge();
    sm.cold_reset=sm.reset=0;
    assert(status(false,0)==0x19935c31235959ULL);
    access(0x61,true,0,false);
    access(0x11,false,0,false);
    sm.valid=1;
    sm.wr=0;
    sm.addr=0x20100063;
    sm.lanes=15;
    sm.eval();
    assert(!sm.selected);
    sm.lanes=1;
    sm.addr=0x60100063;
    sm.eval();
    assert(!sm.selected);
    std::puts("PASS: SMPC pad, status, retained memory, calendar rollover, reset and IRQ");
}
