// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_vdp1.h"
#include "Vfes_saturn_boot_vdp2.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_vdp1 draw;
    Vfes_saturn_boot_vdp2 screen;
    auto edge=[&] {
        draw.clk=screen.clk=0;
        draw.eval();
        screen.eval();
        draw.clk=screen.clk=1;
        draw.eval();
        screen.eval();
    };
    draw.reset=screen.reset=1;
    draw.end_of_list=draw.change_buffer=draw.valid=screen.valid=0;
    edge();
    draw.reset=screen.reset=0;
    draw.valid=screen.valid=1;
    draw.addr=0x25d00004;
    draw.lanes=12;
    draw.wr=1;
    draw.wdata=1<<16;
    draw.eval();
    assert(draw.selected && draw.start_draw && !draw.abort_draw);
    edge();
    draw.wdata=2<<16;
    draw.eval();
    assert(!draw.start_draw);
    edge();
    draw.wr=0;
    draw.addr=0x25d00010;
    draw.end_of_list=1;
    edge();
    draw.end_of_list=0;
    draw.eval();
    assert(draw.rdata==0x20000);
    draw.current_pointer=0x345;
    draw.change_buffer=1;
    draw.eval();
    assert(draw.start_draw);
    edge();
    draw.change_buffer=0;
    draw.eval();
    assert(draw.rdata==0x10000 && !draw.start_draw);
    draw.addr=0x25d00012;
    draw.lanes=3;
    draw.eval();
    assert(draw.rdata==0x345);
    draw.addr=0x25d0000c;
    draw.wr=1;
    draw.lanes=12;
    draw.eval();
    assert(draw.abort_draw);
    screen.addr=0x25f80000;
    screen.wr=1;
    screen.lanes=15;
    screen.wdata=0x80000003;
    edge();
    assert(screen.selected && screen.mode==0x8000);
    screen.addr=0x25f8000c;
    screen.wdata=0x0000c001;
    edge();
    assert(screen.ram_control==0xc001);
    screen.addr=0x25f80020;
    screen.wdata=0x1234cafe;
    edge();
    screen.video_index=16;
    screen.eval();
    assert(screen.video_setting==0x1234);
    screen.video_index=17;
    screen.eval();
    assert(screen.video_setting==0xcafe);
    screen.addr=0x25f80022;
    screen.wdata=0x7788;
    screen.lanes=3;
    edge();
    assert(screen.video_setting==0x7788);
    screen.addr=0x25f80004;
    screen.wr=0;
    screen.lanes=12;
    for(unsigned flags=0;flags<16;flags++) {
        screen.odd=(flags>>1)&1;
        screen.pal=flags&1;
        screen.vblank=flags>>3;
        screen.hblank=(flags>>2)&1;
        screen.eval();
        assert(screen.selected && screen.rdata==(flags<<16));
    }
    screen.wr=1;
    screen.wdata=0;
    edge();
    assert(screen.selected && screen.rdata==0x000f0000);
    screen.addr=0x25f800ac;
    screen.lanes=15;
    screen.wdata=0x80031234;
    edge();
    assert(screen.selected && screen.bkta==0x80031234);
    screen.addr=0x25f800e4;
    screen.wdata=0x21640072;
    edge();
    assert(screen.craofa==0x2164 && screen.craofb==0x72);
    screen.addr=0x25f800f0;
    screen.wdata=0xf9f8fbfa;
    edge();
    screen.addr=0x25f800f4;
    screen.wdata=0xfdfcfffe;
    edge();
    for(unsigned i=0;i<8;i++) assert(((screen.sprite_priority>>(3*i))&7)==i);
    // Repeated page in B1 and 256-colour 8x8 cells in B0.
    auto pair=[&](unsigned off,unsigned value) {
        screen.addr=0x25f80000+off;
        screen.wdata=value;
        edge();
        assert(screen.selected);
    };
    pair(0x00,0x80000000); pair(0x0c,0x000022b0);
    pair(0x20,0x10110000); pair(0x28,0x00121000);
    pair(0x38,0); pair(0xb0,0); pair(0xb4,0);
    pair(0xfc,0x00030000); pair(0xbc,0xffff8143);
    for(unsigned off=0x50;off<0x60;off+=4) pair(off,0x1e1e1e1e);
    assert(screen.rotation_enabled && screen.rotation_plane==30 &&
           screen.rpta==0x38102 && screen.rotation_rank==3);
    for(unsigned n=0;n<16;n++) {
        unsigned off=0x50+(n&12);
        pair(off,0x1e1e1e1e^(1u<<(8*(n&3))));
        assert(!screen.rotation_enabled);
        pair(off,0x1e1e1e1e);
        assert(screen.rotation_enabled);
    }
    pair(0xb4,0x00010000);
    assert(!screen.rotation_enabled);
    pair(0xb4,0);
    pair(0xb0,0x00010000);
    assert(!screen.rotation_enabled);
    pair(0xb0,0);
    pair(0x38,0x80000000);
    assert(!screen.rotation_enabled);
    pair(0x38,0);
    pair(0xfc,0);
    assert(!screen.rotation_enabled);
    screen.wr=0;
    screen.lanes=12;
    screen.addr=0x25f80008;
    screen.eval();
    assert(!screen.selected);
    std::puts("PASS: drawing controls, completion and switch, VDP2 register pairs and scan flags");
}
