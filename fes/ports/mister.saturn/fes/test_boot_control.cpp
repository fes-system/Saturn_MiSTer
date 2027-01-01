// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_control.h"
#include <cassert>
#include <cstdio>
#include <initializer_list>

int main() {
    Vfes_saturn_boot_control dev;
    auto edge=[&] {
        dev.clk=0;
        dev.eval();
        dev.clk=1;
        dev.eval();
    };
    dev.reset=1;
    dev.copy_reply=0;
    dev.copy_result=0;
    dev.valid=0;
    edge();
    dev.reset=0;
    dev.valid=1;
    dev.lanes=15;
    auto store=[&](unsigned offset, unsigned word, bool accepted) {
        dev.wr=1;
        dev.addr=0x25fe0000+offset;
        dev.wdata=word;
        dev.eval();
        assert(bool(dev.selected)==accepted && bool(dev.ready)==accepted);
        edge();
    };
    auto load=[&](unsigned offset, unsigned expected) {
        dev.wr=0;
        dev.addr=0x05fe0000+offset;
        dev.eval();
        assert(dev.selected && !dev.ready);
        edge();
        assert(dev.selected && dev.ready && dev.rdata==expected);
        edge();
    };
    load(0x10,0);
    for (unsigned bank=0;bank<3;bank++) {
        const unsigned base=bank*32;
        store(base,0x6000000+base,true);
        store(base+16,0x100,false);
        store(base+16,0x1,false);
        store(base+16,0,true);
        store(base+24,0,false);
        load(base,0x6000000+base);
        load(base+16,0);
    }
    store(0,0x06045678,true);
    store(4,0x05e01234,true);
    store(8,4,true);
    store(12,0x101,true);
    store(20,0x10107,true);
    store(16,0x101,true);
    load(0x7c,16);
    assert(dev.copy_block && dev.copy_request && !dev.copy_store && dev.copy_address==0x06045678);
    dev.valid=0;
    dev.copy_reply=1;
    dev.copy_result=0x8123fedc;
    edge();
    dev.copy_reply=0;
    dev.valid=1;
    load(0x7c,0x200010);
    assert(dev.copy_request && dev.copy_store && dev.copy_address==0x05e01234);
    assert(dev.copy_lanes==15 && dev.copy_payload==0x8123fedc);
    dev.valid=0;
    dev.copy_reply=1;
    edge();
    assert(!dev.copy_request && dev.dma_done==1);
    dev.copy_reply=0;
    dev.valid=1;
    load(0x7c,0);
    load(0,0x0604567c);
    load(4,0x05e01238);
    store(0x80,0x80fe,true);
    store(0x84,0x12345678,true);
    load(0x80,255);
    store(0x84,0x89abcdef,true);
    load(0x80,0);
    store(0x84,0,true);
    store(0x84,0xf8000000,true);
    store(0x80,0x28000,true);
    dev.valid=0;
    edge();edge();
    dev.valid=1;
    load(0x80,1);
    store(0x80,0x10000,true);
    store(0x88,0,false);
    dev.valid=0;
    edge();
    assert(dev.dsp_end && !dev.dma_fault);
    dev.valid=1;
    load(0x80,0x40002);
    load(0x80,2);
    for (unsigned bank=0;bank<4;bank++) {
        store(0x88,64*bank+63,true);
        for(unsigned n=0;n<64;n++) store(0x8c,0x351abe00+64*bank+n,true);
    }
    for (unsigned bank=0;bank<4;bank++) {
        store(0x88,64*bank+63,true);
        for(unsigned n=0;n<64;n++) load(0x8c,0x351abe00+64*bank+n);
    }
    // Level 0 fills a B-bus region. The DSP reads it while the level
    // transfer is still in flight, then forwards it to another region.
    constexpr unsigned src=0x06008000, tmp=0x05c18000, dst=0x05a01000;
    store(0x80,0x8000,true);
    // RA0, WA0, CT3, 32 reads, wait, CT3, 32 writes, wait, ENDI.
    for(unsigned op : {0x98000000u|tmp/4,0x9c000000u|dst/4,0x1f00u,0xc0010320u,
                       0xd3400004u,0u,0x1f00u,0xc0009320u,0xd3400008u,0u,0xf8000000u})
        store(0x84,op,true);
    store(0,src,true);
    store(4,tmp,true);
    store(8,128,true);
    store(12,0x101,true);
    store(20,7,true);
    store(16,0x101,true);
    store(0x80,0x18000,true);
    dev.valid=0;
    for(unsigned n=0;n<32;n++) edge();
    dev.valid=1;
    load(0x7c,0x12);
    dev.valid=0;
    unsigned beats=0, waits=0, level_done=0;
    for(unsigned cycle=0;cycle<5000 && !dev.dsp_end;cycle++) {
        dev.copy_reply=0;
        if(dev.copy_request) {
            assert(beats<128);
            assert(dev.copy_block==(beats<64));
            bool write=beats<64 ? (beats&1) : beats>=96;
            unsigned index=beats<64 ? beats/2 : beats%32;
            unsigned base=beats<64 ? (write?tmp:src) : (write?dst:tmp);
            assert(dev.copy_store==write && dev.copy_lanes==15 && dev.copy_address==base+index*4);
            if(write) assert(dev.copy_payload==0xe0985000+index);
            if(++waits==1+(beats*17)%23) {
                dev.copy_reply=1;
                dev.copy_result=0xe0985000+index;
                beats++;
                waits=0;
            }
        } else assert(!waits);
        edge();
        if(dev.dma_done) {
            assert(beats==64 && dev.dma_done==1);
            level_done++;
        }
        assert(!dev.dma_fault);
    }
    assert(dev.dsp_end && beats==128 && level_done==1);
    dev.copy_reply=0;
    dev.valid=1;
    load(0x7c,0);
    store(0x98,1,false);
    store(0xa0,0,false);
    store(0xb0,0xffffffff,true);
    load(0xb0,0xffffffff);
    dev.reset=1;
    edge();
    dev.reset=0;
    load(0xb0,0);
    // A missing cartridge responds to reads of either chip select.
    auto cartridge=[&](unsigned address,unsigned mask,unsigned expected) {
        dev.addr=address;
        dev.lanes=mask;
        dev.wr=0;
        dev.eval();
        assert(bool(dev.selected)==bool(expected) && dev.ready==dev.selected);
        if (expected) assert(dev.rdata==expected);
        edge();
        dev.wr=1;
        dev.eval();
        assert(!dev.selected && !dev.ready);
        edge();
    };
    for (unsigned alias : {0u,0x20000000u}) {
        for (unsigned base : {0x02000000u,0x03fffffcu,0x04000000u,0x04fffffcu}) {
            unsigned a=base|alias;
            cartridge(a,15,0xffffffff);
            cartridge(a,12,0xffff0000);
            cartridge(a+2,3,0xffff);
            for(unsigned k=0;k<4;k++) cartridge(a+k,8u>>k,0xff000000u>>(8*k));
            cartridge(a,0,0);
            cartridge(a,5,0);
            cartridge(a+1,15,0);
            cartridge(a+2,12,0);
        }
        cartridge(alias|0x01ffffff,1,0);
        cartridge(alias|0x05000000,15,0);
    }
    cartridge(0x42000000,15,0);
    cartridge(0x82000000,15,0);
    std::puts("PASS: SCU latency, DMA setup and status, DSP host ports and empty cartridge reads");
}
