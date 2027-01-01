// SPDX-License-Identifier: GPL-3.0-or-later
// No firmware required. Exercise the native shell bus with byte offsets
// in the caller's file order and all SH bus masks.
#include "Vfes_saturn_boot_memory.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <utility>

int main() {
    Vfes_saturn_boot_memory m;
    auto edge=[&] {
        m.clk=0;
        m.eval();
        m.clk=1;
        m.eval();
    };
    m.download=m.upload_write=m.valid=m.wr=m.ram_wait=m.ram_return=0;
    m.reset=1;
    edge();
    m.reset=0;
    m.download=1;
    m.upload_write=1;
    m.upload_address=0;
    m.upload_data=0x4567;
    edge();
    m.ram_wait=1;
    m.upload_write=0;
    m.download=0;
    for(unsigned i=0;i<5;i++) {
        edge();
        assert(m.ram_write && m.upload_wait && !m.loaded && m.ram_mask==3);
        assert(m.ram_address==0x6000000 && (m.ram_wdata & 0xffff)==0x4567);
    }
    m.ram_wait=0;
    edge();
    edge();
    assert(m.invalid_image && !m.loaded);
    m.download=1;
    m.upload_write=1;
    m.upload_address=2;
    edge();
    assert(m.invalid_image && !m.ram_write);
    m.download=m.upload_write=0;
    edge();

    m.download=1;
    for(unsigned i=0;i<(1<<19);i+=2) {
        m.upload_address=i;
        m.upload_data=i>>1;
        m.upload_write=1;
        edge();
        assert(m.ram_address==0x6000000+(i>>3) && m.ram_mask==(3<<(i&7)));
        assert((m.ram_wdata>>((i&7)*8)&65535)==(i>>1&65535));
        m.upload_write=0;
        edge();
    }
    m.download=0;
    edge();
    assert(m.loaded && !m.invalid_image);
    m.valid=1;
    m.lanes=15;
    for(unsigned base : {0u,0x200000u,0x6000000u}) {
        for(unsigned seg : {0u,0x20000000u}) {
            for(unsigned offset : {0u,4u,0x7fffcu}) {
                m.addr=seg|base|offset;
                m.ram_wait=1;
                edge();
                const unsigned expected=0x6000000+(base==0?0:base==0x200000?0x20000:0x40000)+(offset>>3);
                assert(m.selected && m.ram_address==expected && m.ram_read && !m.ready);
                m.ram_wait=0;
                edge();
                assert(!m.ram_read && !m.ready);
                edge();
                m.ram_return=1;
                m.ram_rdata=0xfedcba9876543210ULL;
                m.eval();
                assert(m.ready && m.rdata==(offset&4 ? 0x98badcfeu : 0x10325476u));
                edge();
                m.ram_return=0;
            }
        }
    }
    m.wr=1;
    // No alias to the sound bank or either work RAM. The unwired
    // high byte of each word reads pulled high and ignores writes.
    for(unsigned a : {0x00180000u,0x2018fffcu}) {
        m.addr=a;
        m.lanes=15;
        m.wr=1;
        m.wdata=0x01020304;
        m.eval();
        assert(m.selected && m.ram_write);
        assert(m.ram_address==0x60b0000+((a&65535)>>3));
        assert(m.ram_mask==((a&4)?0xa0:0x0a));
        edge();
        m.wr=0;
        edge();
        m.ram_return=1;
        m.ram_rdata=0xfedcba9876543210ULL;
        m.eval();
        assert(m.ready && m.rdata==((a&4)?0xffbafffeu:0xff32ff76u));
        edge();
        m.ram_return=0;
    }
    m.wr=1;
    m.wdata=0x01020304;
    for(unsigned a : {0x002ffff8u,0x260ffffcu}) {
        m.addr=a;
        for(unsigned lanes=1;lanes<=15;lanes++) {
            m.lanes=lanes;
            m.ram_wait=1;
            edge();
            assert(m.ram_write && !m.ready);
            unsigned expected=0;
            for(unsigned i=0;i<4;i++) if (lanes&(8u>>i)) expected|=1u<<((a&4)+i);
            assert(m.ram_mask==expected && m.ram_wdata==0x0403020104030201ULL);
            m.ram_wait=0;
            m.eval();
            assert(m.ram_write && m.ready);
            edge();
        }
    }
    for(unsigned a : {0u,0x10001fu,0x060fffffu,0x80100000u,0xe0000000u}) {
        m.addr=a;
        if(a==0x060fffffu)m.lanes=0;
        m.eval();
        assert(!m.selected && !m.ready && !m.ram_write && !m.ram_read);
    }
    m.wr=0;
    m.lanes=15;
    for(unsigned a : {0x80000u,0x100000u,0x300000u,0x40000000u,0xe0000000u}) {
        m.addr=a;
        m.eval();
        assert(!m.selected && !m.ready && !m.ram_read);
    }
    // Last aligned word and the first address outside each CPU window.
    for (auto block : {std::pair{0x05a00000u,0x80000u}, {0x05c00000u,0x80000u}, {0x05c80000u,0x40000u},
                       {0x05e00000u,0x80000u}, {0x05f00000u,0x1000u}}) {
        for (auto bias : {0u,0x20000000u}) {
            unsigned start=block.first, size=block.second;
            for (auto off : {0u,size-4}) {
                m.addr=start+bias+off;
                m.eval();
                const unsigned base=start==0x05a00000 ? 0x500000 :
                                    start==0x05c00000 ? 0x300000 :
                                    start==0x05c80000 ? 0x380000 :
                                    start==0x05e00000 ? 0x400000 : 0x480000;
                assert(m.selected && m.ram_read && m.ram_address==0x6000000+(base+off)/8);
            }
            if(start!=0x05c00000u) {
                m.addr=start+bias+size;
                m.eval();
                assert(!m.selected && !m.ram_read);
            }
        }
    }
    m.download=1;
    m.upload_write=1;
    m.upload_address=1;
    edge();
    assert(m.invalid_image && !m.loaded);
    std::puts("PASS: firmware admission, DDR backpressure, ROM protection and work RAM aliases");
}
