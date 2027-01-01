// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vtest_capture.h"
#include <cassert>
#include <cstdio>

int main() {
    Vtest_capture t;
    unsigned delay=0, lines=0, frames=0;
    bool cpu=false;
    t.mode=0x8000;
    t.bkta=0x80000000;
    t.cpu_read=t.cpu_write=0;
    for(unsigned i=0;i<6*427*263*4;++i) {
        t.clk=0;
        t.machine_clk=0;
        t.reset=i<10;
        t.ram_wait=i%17<2;
        t.ram_return=delay==1;
        t.eval();
        assert(!t.missed);
        if(t.ram_return) assert(t.cpu_return==cpu);
        if(delay) --delay;
        if(t.ram_read && !t.ram_wait) {
            assert(!delay && !t.ram_return);
            cpu=t.ram_address==0x6000001;
            delay=5;
            if(!cpu) {
                assert(t.ram_address>=0x6080000 && t.ram_address<0x6080038);
                // Even lines red, odd lines green, big-endian guest.
                t.ram_rdata=0xe0031f00e0031f00ULL;
            }
        }
        bool taken=t.cpu_read && !t.cpu_wait;
        t.clk=1;
        t.machine_clk=1;
        t.eval();
        if(taken) t.cpu_read=0;
        if(!t.reset && i%103==0 && !delay) t.cpu_read=1;
        if(t.line_we) {
            if(frames>=1) {
                assert(t.line_y==lines/40 && t.line_beat==lines%40);
                unsigned expected=t.line_y%2 ? 0x07e007e0 : 0xf800f800;
                for(int n=0;n<4;++n) assert(t.line_data[n]==expected);
            }
            ++lines;
        }
        if(t.frame_done) {
            if(frames>=1) {
                assert(t.frame_width==320 && t.frame_height==224 && lines==8960);
                puts("PASS: DE25 native capture, 320x224 RGB565, 8960 beats");
                return 0;
            }
            ++frames;
            lines=0;
        }
    }
    return 1;
}
