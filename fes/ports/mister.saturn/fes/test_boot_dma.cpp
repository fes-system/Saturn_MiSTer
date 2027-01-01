// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_dma.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <map>
#include <vector>

struct Bus {
    Vfes_saturn_boot_dma t;
    std::map<unsigned,uint8_t> bytes;
    unsigned base=0, step=0;
    void edge() {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    }
    void reset() {
        t.reset=1;
        t.valid=t.reply=t.dsp_active=t.dsp_wait=t.dsp_b=0;
        edge();
        t.reset=0;
        bytes.clear();
        assert(!t.done && !t.request && !t.fault);
    }
    void set(unsigned offset, unsigned word, bool accepted=true) {
        t.valid=t.wr=1;
        t.offset=offset;
        t.wdata=word;
        t.eval();
        assert(bool(t.selected)==accepted);
        edge();
        t.valid=0;
        t.eval();
    }
    void get(unsigned offset,unsigned expected) {
        t.valid=1;
        t.wr=0;
        t.offset=offset;
        edge();
        assert(t.selected && t.rdata==expected);
        t.valid=0;
        t.eval();
    }
    void begin(unsigned channel, unsigned src, unsigned dst, unsigned n, unsigned stride, unsigned mode) {
        base=channel<<5;
        set(base,src);
        set(base+4,dst);
        set(base+8,n);
        set(base+12,0x100|stride);
        set(base+20,mode);
        set(base+16,0x101);
        assert(!t.done);
    }
    void word(unsigned addr,uint32_t w) {
        for (int i=3;i>=0;i--) {
            bytes[addr+i]=w;
            w>>=8;
        }
    }
    void beat() {
        const unsigned a=t.location, mask=t.lanes, data=t.payload;
        const bool store=t.store;
        assert(t.request && !t.fault && !t.done);
        assert(mask==(8>>(a&3)) || (!(a&1) && mask==((a&2)?3:12)) || (!(a&3) && mask==15));
        for(unsigned j=0;j<(step%4);j++) {
            t.result=~step;
            edge();
            assert(t.request && t.store==store && t.location==a && t.lanes==mask);
            if(store) assert(data==t.payload);
            assert(!t.done);
        }
        uint32_t value=0;
        for (unsigned i=0;i<4;i++) {
            value=(value<<8)|0x55;
            if (!(mask&(8>>i))) continue;
            const unsigned pos=(a&~3u)+i;
            if(store) bytes[pos]=data>>(24-8*i);
            else {
                assert(bytes.count(pos));
                value=(value&0xffffff00)|bytes.at(pos);
            }
        }
        t.result=value;
        t.reply=1;
        edge();
        t.reply=0;
        t.eval();
        step++;
    }
    void finish() {
        for (unsigned i=0;i<1024 && !t.done;i++) beat();
        assert(t.done==(1u<<(base>>5)) && !t.request && !t.fault);
        edge();
        assert(!t.done && !t.request);
        get(0x7c,0);
    }
};

int main() {
    Bus b;
    const unsigned h=0x06008000,v=0x05e40000;
    unsigned cases=0;
    // Byte-by-byte reference, independent of how accesses are packed.
    for(unsigned channel=0;channel<3;channel++)
    for(unsigned back=0;back<2;back++)
    for(unsigned a=0;a<4;a++) for(unsigned d=0;d<4;d++)
    for(unsigned stride=0;stride<8;stride++)
    for(unsigned n:{1u,2u,3u,4u,5u,11u,32u,37u}) {
        b.reset();
        const unsigned src=(back?v:h)+a,dst=(back?h:v)+d;
        for(unsigned i=0;i<n;i++) b.bytes[src+i]=(37*i+9*d+n)&255;
        auto reference=b.bytes;
        unsigned to=dst;
        for(unsigned i=0;i<n;i++) {
            reference[to]=reference.at(src+i);
            if(back || !(to&1)) ++to;
            else to=(to&~1u)+(stride?(1u<<stride):0);
        }
        bool update=(cases%2)==0;
        b.begin(channel,src,dst,n,stride,update?0x10107:7);
        b.finish();
        assert(b.bytes==reference);
        b.get(b.base,update?src+n:src);
        b.get(b.base+4,update?to:dst);
        ++cases;
    }
    // Two indirect entries. Update advances the table rather than
    // substituting the last destination. Only the final item signals.
    for(unsigned level=0;level<3;level++) for (bool update:{false,true}) {
        b.reset();
        b.word(h,8); b.word(h+4,v); b.word(h+8,h+64);
        b.word(h+12,4); b.word(h+16,v+24); b.word(h+20,0x80000000u|(h+72));
        for(unsigned i=0;i<12;i++) b.bytes[h+64+i]=0xc0+i;
        b.begin(level,0,h,1,1,0x1000007|(update?256:0));
        b.get(0x7c,16u<<(4*level));
        b.set(b.base+4,0,false);
        b.set(((level+1)%3)*32+16,0x101,false);
        b.finish();
        for(unsigned i=0;i<12;i++) assert(b.bytes.at(v+i+(i>=8?16:0))==0xc0+i);
        b.get(b.base+4,h+(update?24:0));
    }
    b.reset();
    b.begin(0,h,v,0,1,7);
    b.word(h,0x34567890);
    b.beat();b.beat();
    assert(b.t.request && b.t.location==h+4);
    b.set(0x60,1);
    assert(!b.t.request && !b.t.done);
    b.begin(1,h,0x0180000,4,1,7);
    assert(b.t.fault && !b.t.request && !b.t.done);
    b.set(0x60,1);
    assert(!b.t.fault);
    b.set(20,1);
    b.set(16,0x101,false);
    assert(!b.t.request);
    b.begin(0,h,v,32,1,7);
    b.reset();
    std::printf("PASS: SCU DMA, %u transfers with wait states, descriptor chains, stop and reset\n",cases);
}
