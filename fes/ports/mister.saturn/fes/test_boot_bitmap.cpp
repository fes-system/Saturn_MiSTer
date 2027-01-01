// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_bitmap.h"
#include <cassert>
#ifdef FES_ADDRESS_TEST
#include "Vfes_saturn_boot_memory.h"
#endif
#include <cstdio>
#include <initializer_list>

int main() {
    Vfes_saturn_boot_bitmap v;
    unsigned outstanding=0;
    auto edge=[&] {
        v.clk=0;
        v.eval();
        v.clk=1;
        v.eval();
    };
    v.reset=1;
    v.stopped=v.cpu_write=v.mem_wait=v.mem_return=v.pixel=v.ce_pix=0;
    v.sprite=0;
    v.sprite_priority=5;
    v.spctl=32;
    v.craofb=0;
    v.cram_mode=1;
    v.cell_dot=v.cell_bank=v.cell_rank=v.cell_opaque=0;
    v.lower_dot=v.lower_bank=v.lower_rank=v.lower_opaque=0;
    v.rotation_dot=v.rotation_bank=v.rotation_rank=v.rotation_opaque=0;
    v.clofen=v.clofsl=v.offset_a=v.offset_b=0;
    v.mode=0x8000;
    v.bgon=7;
    v.chctla=0x1212;
    v.bmpna=0x100;
    v.mpofn=0x210;
    v.prina=0x406;
    v.craofa=0;
    v.scroll_x0=v.scroll_x1=v.scroll_y0=v.scroll_y1=0;
    v.background=0x112233;
    edge();
    v.reset=0;
    v.cpu_write=1;
    v.cpu_address=0x6090000;
    v.cpu_mask=0x0c;
    v.cpu_wdata=0x1f000000;
    edge();
    v.cpu_address=0x6090040;
    v.cpu_mask=0x30;
    v.cpu_wdata=0xe00300000000ULL;
    edge();
    v.cpu_address=0x6090080;
    v.cpu_mask=0x03;
    v.cpu_wdata=0x007c;
    edge();
    v.cpu_write=0;
    v.cpu_address=0x6000000;
#ifdef FES_ADDRESS_TEST
    // Ask the real SH-2 decoder rather than duplicating the scanout's DDR
    // base. A prefetch in work RAM can otherwise pass a synthetic image test.
    Vfes_saturn_boot_memory cpu;
    cpu.reset=cpu.download=cpu.upload_write=cpu.wr=0;
    cpu.valid=1;
    cpu.lanes=15;
#endif
    unsigned requests=0;
    for(unsigned i=0;i<4*427*3;++i) {
        v.y=(262+i/(427*4))%263;
        v.x=i/4%427;
        v.ce_pix=i%4==3;
        v.pixel=v.ce_pix && v.x<320 && v.y<224;
        v.mem_wait=i%29<3;
        v.mem_return=outstanding==1;
        v.clk=0;
        v.eval();
        assert(!v.missed);
        if (outstanding) --outstanding;
        if(v.mem_read && !v.mem_wait) {
            assert(!outstanding && !v.mem_return);
            unsigned line=requests/82, bank=(requests/41)&1, offset=requests%41;
            assert(bank<2 && v.mem_address==0x6080000+line*64+bank*16384+offset);
#ifdef FES_ADDRESS_TEST
            cpu.addr=0x25e00000u+(bank<<17)+line*512+offset*8;
            cpu.eval();
            assert(cpu.selected && v.mem_address==cpu.ram_address);
#endif
            v.mem_rdata=bank ? 0x0200020202000202ULL : 0x0000010100000101ULL;
            ++requests;
            outstanding=4;
        }
        if(v.pixel && v.y<2) {
            // At equal priority the front plane wins. Transparent dot zero
            // exposes the lower plane or the underlying back colour.
            unsigned dot=(v.x+v.y)%4;
            assert(v.rgb==(dot<2 ? 0xff0000u : dot==2 ? 0x112233u : 0x00ff00u));
        }
        edge();
        if(i==427*4*2-1) v.scroll_x0=v.scroll_x1=1;
    }
    assert(requests==246);
    // Compare the three VDP2 sources and direct-RGB VDP1 at the same dot.
    v.y=1;
    v.x=1;
    v.pixel=0;
    v.ce_pix=0;
    v.cell_rank=3;
    v.cell_dot=0;
    v.cell_bank=2;
    v.cell_opaque=1;
    edge(); edge();
    assert(v.rgb==0x0000ffu);
    // At equal priority NBG2 wins. With higher NBG3 priority its
    // palette and selected, saturating signed colour offset take over.
    v.lower_opaque=1;
    v.lower_dot=1;
    v.lower_rank=v.cell_rank;
    edge(); edge();
    assert(v.rgb==0x0000ffu);
    v.lower_rank=4;
    edge(); edge();
    assert(v.rgb==0xff0000u);
    v.clofen=8;
    v.offset_a=(255u<<18)|(256u<<9)|0x2a;
    edge(); edge();
    assert(v.rgb==0xff002au);
    v.clofsl=8;
    v.offset_b=(448u<<18)|(123u<<9)|511u;
    edge(); edge();
    assert(v.rgb==0xbf7b00u);
    v.lower_opaque=v.clofen=v.clofsl=0;
    v.sprite=0x83e0;
    edge(); edge();
    assert(v.rgb==0x00ff00u);
    v.x=0;
    edge(); edge();
    assert(v.rgb==0xff0000u);
    v.sprite_priority=6;
    edge(); edge();
    assert(v.rgb==0x00ff00u);
    // Each type selects its own priority. The high attribute bits
    // above the palette address have no effect on the colour. Offset
    // the palette bank to wrap around to the green test colour.
    constexpr unsigned shifts[]={14,13,14,13,13,12,12,12};
    constexpr unsigned choices[]={4,8,2,4,4,8,8,8};
    constexpr unsigned depths[]={11,11,11,11,10,11,10,9};
    for(unsigned format=0;format<8;format++) {
        unsigned colour_page=(1u<<(depths[format]-8))-1;
        v.spctl=format;
        v.craofb=((9-colour_page)&7)<<4;
        for(unsigned n=0;n<choices[format];n++) {
            v.sprite=(n<<shifts[format])|0x702;
            for(unsigned slot=0;slot<8;++slot) {
                v.sprite_priority=6u<<(3*slot);
                edge(); edge();
                assert(v.rgb==(slot==n ? 0x00ff00u : 0xff0000u));
            }
        }
        v.spctl|=32;
        v.sprite=0xffe0;
        v.sprite_priority=7;
        edge(); edge();
        assert(v.rgb==0x00ffffu);
        v.sprite_priority=7<<21;
        edge(); edge();
        assert(v.rgb==0xff0000u);
    }
    v.spctl=32;
    v.sprite_priority=7;
    v.cram_mode=2;
    v.craofb=0;
    v.mem_return=v.mem_wait=0;
    v.cpu_write=1;
    v.cpu_address=0x6090001;
    v.cpu_mask=0xff;
    v.cpu_wdata=0xc5a97b0078563480ULL;
    edge();
    v.cpu_write=0;
    for(unsigned off:{0u,0x400u}) {
        v.sprite=off+2;
        edge(); edge();
        assert(v.rgb==0x785634u);
        v.sprite=off+3;
        edge(); edge();
        assert(v.rgb==0xc5a97bu);
        v.sprite=0xfc00;
        edge(); edge();
        assert(v.rgb==0x0000ffu);
    }
    // A one-byte write must preserve the other channels and entry.
    v.cpu_write=1;
    v.cpu_mask=2;
    v.cpu_wdata=0xf200;
    edge();
    v.cpu_write=0;
    v.sprite=2;
    edge(); edge();
    assert(v.rgb==0x7856f2u);
    // At a tie RBG0 is in front of normal screens, behind sprites.
    // The rotation bank uses CRAOFB[2:0] and colour offset bit 4.
    v.rotation_dot=3;
    v.rotation_bank=3;
    v.rotation_rank=7;
    v.rotation_opaque=1;
    v.craofb=1;
    edge(); edge();
    assert(v.rgb==0x7856f2u);
    v.sprite=0;
    edge(); edge();
    assert(v.rgb==0xc5a97bu);
    v.clofen=16;
    v.clofsl=0;
    v.offset_a=(1u<<18)|(2u<<9)|3;
    edge(); edge();
    assert(v.rgb==0xc6ab7eu);
    v.clofen=0;
    v.rotation_opaque=0;
    v.craofb=0;
    v.cram_mode=0;
    v.sprite=0x401;
    edge(); edge();
    assert(v.rgb==0xff0000u);
    v.sprite=v.cell_opaque=0;
    v.craofb=0;
    // Forced blank hides the plane, while prefetch carries on for the next
    // line. Re-enable with the same mode one dot into active video.
    v.mode=0;
    v.y=2;
    v.x=0;
    v.pixel=v.ce_pix=1;
    v.mem_return=v.mem_wait=0;
    edge();
    assert(v.rgb==v.background);
    // Keep this address even while a palette write is snooped.
    v.mem_wait=1;
    edge();
    assert(v.mem_read);
    const auto held=v.mem_address;
    v.cpu_write=1;
    v.cpu_address=0x6090020;
    v.x=1;
    v.mode=0x8000;
    edge();
    assert(v.mem_read && v.mem_address==held);
    v.cpu_write=0;
    v.y=3;
    v.x=0;
    edge();
    assert(v.missed && v.rgb==v.background);
    v.reset=1;
    edge();
    assert(!v.missed);
    // A one-cycle stop can hit either a held command or an accepted
    // word. Its late reply must not start another read of the old line.
    for (bool pending:{false,true}) {
        v.reset=0;
        v.x=0;
        v.y=5;
        v.mem_wait=1;
        edge();
        assert(v.mem_read);
        const auto address=v.mem_address;
        v.x=1;
        if(pending) {
            v.mem_wait=0;
            edge();
        }
        v.stopped=1;
        edge();
        v.stopped=0;
        for(int i=0;i<17;++i) {
            edge();
            assert(v.mem_read==!pending && v.mem_address==address);
        }
        v.mem_wait=0;
        edge();
        assert(!v.mem_read);
        v.mem_return=1;
        v.mem_rdata=~0ULL;
        edge();
        v.mem_return=0;
        for(int i=0;i<20;++i) {
            edge();
            assert(!v.mem_read && !v.missed);
        }
        v.y=9;
        v.x=0;
        edge();
        assert(v.mem_read && v.mem_address!=address);
        v.reset=1;
        edge();
    }
    puts("PASS: NBG0/1 DDR reads, interrupted fetches, palette lanes, scroll, transparency and line swap");
}
