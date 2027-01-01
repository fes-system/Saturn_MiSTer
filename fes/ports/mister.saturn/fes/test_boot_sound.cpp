// SPDX-License-Identifier: GPL-3.0-or-later
#include <initializer_list>
#include "Vfes_saturn_boot_sound.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_sound s;
    auto edge=[&] {
        s.clk=0;
        s.eval();
        s.clk=1;
        s.eval();
    };
    s.valid=s.wr=s.reset=1;
    s.request=s.store=s.sample=0;
    s.position=0;
    s.slot_read=s.slot_address=0;
    s.fm_step=s.fm_sample=s.modulation=0;
    s.addr=0x25b00400;
    s.lanes=15;
    s.wdata=0xffffffff;
    edge();
    assert(!s.selected && s.rdata==0);
    s.reset=0;
    edge();
    assert(s.selected && s.rdata==0x030f01ff);
    s.lanes=12;
    s.wdata=0x01000000;
    edge();
    assert(s.rdata==0x010001ff);
    s.addr=0x05b00402;
    s.lanes=3;
    s.wdata=0x81;
    edge();
    assert(s.rdata==0x01000081);
    s.addr=0x25b00400;
    s.lanes=8;
    s.wdata=0x02000000;
    edge();
    assert(s.selected && s.rdata==0x02000081);
    s.addr++;
    s.lanes=4;
    s.wdata=0x00090000;
    edge();
    assert(s.selected && s.rdata==0x02090081);
    s.addr=0x05b00402;
    s.lanes=3;
    s.wr=0;
    s.wdata=0;
    edge();
    assert(s.selected && s.rdata==0x02090081);
    for(unsigned a : {0x05b00404u,0x05b00403u,0x45b00402u}) {
        s.addr=a;
        edge();
        assert(!s.selected);
    }
    s.wr=1;
    for (unsigned slot=0;slot<32;++slot) {
        s.addr=0x25b00014+slot*32;
        s.lanes=15;
        s.wdata=0x12345600+slot;
        edge();
        assert(s.selected);
        s.addr+=3;
        s.lanes=1;
        s.wdata=slot+32;
        edge();
        assert(s.selected);
        ++s.addr;
        edge();
        assert(!s.selected);
    }
    s.wr=0;
    s.lanes=15;
    for (unsigned slot=0;slot<32;++slot) {
        s.addr=0x05b00014+slot*32;
        s.clk=0;
        s.eval();
        assert(s.selected && !s.ready);
        edge();
        assert(s.selected && s.ready && s.rdata==0x12345620+slot);
        edge();
    }
    s.valid=0;
    auto access=[&](unsigned reg, bool write, unsigned datum=0, unsigned mask=3) {
        s.request=1;
        s.offset=reg/2;
        s.value=datum;
        s.store=write;
        s.mask=mask;
        s.clk=0;
        s.eval();
        assert(s.decoded);
        if (!s.done) edge();
        assert(s.done);
        unsigned value=s.result;
        edge();
        s.request=0;
        edge();
        assert(!s.done);
        return value;
    };
    // Both CPUs use the same slot and parameter storage. Only enabled
    // byte lanes change. DSP coefficients occupy bits 15 through 3.
    assert(access(0x14,false)==0x1234);
    access(0x16,true,0x2310);
    access(0x16,true,0x45ff,2);
    assert(access(0x16,false)==0x4510);
    for (unsigned slot=0;slot<32;++slot) {
        unsigned off=slot*32;
        access(off,true,slot+1);
        for(unsigned a=24;a<32;a+=2) access(off+a,true,0xffff);
    }
    for (unsigned slot=0;slot<32;++slot) {
        assert(access(slot*32,false)==slot+1);
        for(unsigned a=24;a<32;a+=2) {
            s.offset=(slot*32+a)/2;
            s.eval();
            assert(!s.decoded);
        }
    }
    assert(access(0x400,false)==0x209);
    assert(!s.keys);
    // Store KEY_ON bits independently, then commit a simultaneous chord.
    for(unsigned n=0;n<32;n++) {
        access(n*32,true,0x0800+n);
        assert(!s.keys);
        access(n*32,true,0x1000,1);
        assert(!s.keys);
    }
    access(31*32,true,0x1800,2);
    assert(s.keys==0xffffffffu);
    for(unsigned n=0;n<32;n++) {
        assert(access(32*n,false)==0x800);
        access(32*n,true,0x1000+n);
        assert(s.keys==uint32_t(0xfffffffeu<<n));
        s.slot_address=n;
        s.slot_read=1;
        s.request=s.store=1;
        s.offset=n*16+1;
        s.value=0xb100+n;
        s.mask=3;
        edge();
        assert(s.done && !s.slot_valid);
        s.request=0;
        edge();
        assert(s.slot_valid && s.slot_data[0]==((n<<16)|0xb100|n));
        assert(s.slot_data[5]==(n==0 ? 0x12344510 : 0x12345620+n));
        s.slot_read=0;
        edge();
        assert(!s.slot_valid);
    }
    s.valid=s.wr=1;
    s.addr=0x05b00060;
    s.lanes=8;
    s.wdata=0x18000000;
    s.slot_read=1;
    edge();
    assert(s.selected && !s.slot_valid && s.keys==8);
    s.slot_read=s.valid=0;
    for(unsigned slot=0;slot<32;++slot) {
        access(0x408,true,(slot<<11)|0x7ff);
        assert(s.monitor==slot);
        access(0x408,true,0,1);
        assert(s.monitor==slot);
        for(unsigned block=0;block<16;++block) {
            s.position=block;
            assert(access(0x408,false)==block<<7);
        }
    }
    s.valid=s.wr=1;
    s.addr=0x05b00408;
    s.lanes=12;
    s.wdata=9u<<27;
    edge();
    assert(s.selected && s.monitor==9);
    s.wr=0;
    edge();
    assert(s.selected && s.rdata==15u<<23);
    s.lanes=15;
    edge();
    assert(!s.selected);
    s.addr+=2;
    s.lanes=3;
    edge();
    assert(!s.selected);
    s.valid=0;
    for (unsigned a : {0x600u,0x67eu,0x700u,0x77eu,0x780u,0x7beu,0x800u,0xbfeu,0xec0u,0xedeu}) {
        access(a,true,0x7fff);
        assert(access(a,false)==((a>=0x700 && a<0x780) ? 0x7ff8u : 0x7fffu));
    }
    for (unsigned a=0xc00; a<0xec0; a+=4) {
        access(a,true,0xffff);
        access(a+2,true,a);
        assert(access(a,false)==(a<0xe80 ? 255u : 15u));
        assert(access(a+2,false)==a);
    }
    for (unsigned a : {0x404u,0x680u,0x7c0u,0xee4u,0xffeu}) {
        s.offset=a/2;
        s.eval();
        assert(!s.decoded);
    }
    assert(access(0xee0,false)==0 && access(0xee2,false)==0);
    s.ext_left=0x381c;
    s.ext_right=0xe00d;
    s.sample=1;
    edge();
    s.sample=0;
    s.ext_left=s.ext_right=0;
    assert(access(0xee0,false)==0x381c && access(0xee2,false)==0xe00d);
    s.store=1;
    s.addr=0x25b00ee0;
    s.valid=s.wr=1;
    s.lanes=15;
    s.eval();
    assert(!s.decoded && !s.selected);
    s.store=s.wr=0;
    s.eval();
    assert(s.selected && s.ready && s.rdata==0x381ce00d);
    s.valid=0;
    for (unsigned a=0x7c0;a<0x800;a+=2) access(a,true,0);
    assert(access(0x780,false)==0x7fff && access(0x7be,false)==0x7fff);
    assert(access(0x800,false)==0x7fff);
    s.addr=0x25b00700;
    s.valid=1;
    s.wr=1;
    s.wdata=0x5555aaaau;
    s.lanes=15;
    s.request=1;
    s.offset=0x380;
    s.store=0;
    edge();
    assert(s.selected && s.ready && !s.done);
    s.valid=0;
    edge();
    assert(s.done && s.result==0x5550);
    s.request=0;
    edge();
    assert(access(0x702,false)==0xaaa8);
    for (unsigned n=0;n<3;++n) for (unsigned divider=0;divider<8;++divider) {
        unsigned flag=64u<<n;
        access(0x422,true,0x7ff);
        access(0x42e,true,0x7ff);
        access(0x418+2*n,true,(divider<<8)|0xfc);
        access(0x424,true,0xe0);
        access(0x426,true,0xc0);
        access(0x428,true,0x80);
        access(0x41e,true,flag);
        unsigned ticks=3<<divider;
        s.sample=1;
        for(unsigned j=0;j<ticks;++j) {
            assert(!s.level);
            edge();
        }
        s.sample=0;
        assert(s.level==(n ? 7 : 3));
        assert((access(0x420,false)&0x7c0)==(0x400|flag));
        access(0x422,true,flag);
        assert(!s.level);
        assert(access(0x42c,false)&flag);
        access(0x42e,true,flag);
        assert(!(access(0x42c,false)&flag));
    }
    // A prescaler write on the due tick takes priority over an increment.
    access(0x422,true,0x7ff);
    access(0x418,true,0xfe);
    s.sample=1;
    access(0x418,true,0x200,2);
    s.sample=0;
    assert(!(access(0x420,false)&64));
    s.sample=1;
    for(unsigned i=0;i<3;i++) edge();
    s.sample=0;
    assert(access(0x420,false)&64);
    access(0x422,true,64);
    access(0x420,true,0x7ff);
    assert(access(0x420,false)==0x420);
    access(0x41e,true,32);
    assert(s.level==1);
    access(0x422,true,32);
    assert(!s.level);
    access(0x42c,true,32);
    assert(!s.main_irq);
    access(0x42a,true,32);
    assert(s.main_irq && !s.level);
    access(0x42e,true,32);
    assert(!s.main_irq);
    puts("PASS: shared SCSP registers, DSP storage, prescalers and pending interrupts");
}
