// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_raster.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_raster r;
    auto edge=[&] {
        r.clk=0;
        r.eval();
        r.clk=1;
        r.eval();
    };
    r.reset=1;
    r.tick=1;
    r.mode=0;
    edge();
    r.reset=0;
    for (unsigned frame=0;frame<3;++frame) {
        const unsigned width=frame==1 ? 352 : 320;
        const unsigned height=frame==1 ? 240 : 224;
        const unsigned dots=frame==1 ? 455 : 427;
        r.mode=frame==0 ? 0x8011 : 0x8002;
        unsigned count=0;
        for(unsigned y=0;y<263;++y) for(unsigned x=0;x<dots;++x) {
            r.tick=0;
            edge();
            assert(!r.pixel);
            r.tick=1;
            for(unsigned phase=0;phase<4;++phase) {
                r.clk=0;
                r.eval();
                assert(r.x==x && r.y==y);
                assert(r.hblank==(x>=width) && r.vblank==(y>=height));
                assert(r.hsync==(x>=width+18 && x<width+50));
                assert(r.vsync==(y>=244 && y<247));
                assert(!(r.pixel && (r.hsync || r.vsync)));
                assert(r.supported==(frame!=2));
                assert(r.pixel==(frame!=2 && x<width && y<height && phase==3));
                count+=r.pixel;
                edge();
            }
        }
        assert(count==(frame==2 ? 0 : width*height));
    }
    puts("PASS: NTSC blanking, tick holds, frame-boundary mode updates and pixel counts");
}
