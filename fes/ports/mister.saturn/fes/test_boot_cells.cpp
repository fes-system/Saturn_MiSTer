// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_cells.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

static void check_size(bool large, bool wide) {
    Vfes_saturn_boot_cells t;
    t.mode=0x8000;
    t.bgon=4;
    t.chctlb=large ? 3 : 2;
    t.pncn=wide ? 0 : 0x8008;
    t.mpofn=0x210;
    t.mpabn=0x0202;
    t.mpcdn=0x0202;
    t.plsz=t.scroll_x=t.scroll_y=0;
    t.reset=1;
    t.stopped=t.wait_req=t.returned=t.ce_pix=t.pixel=0;
    auto edge=[&] {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    };
    edge();
    t.reset=0;
    unsigned wait=0, reads=0, held=0;
    const unsigned size=large ? 16 : 8;
    const unsigned stride=wide ? 4 : 2;
    const unsigned names=320/size*stride/8;
    const unsigned table=large ? (wide ? 0x6080400 : 0x6088200) :
                                 (wide ? 0x6081000 : 0x6080800);
    // Keep the first map request waiting for eight lines. Compare each
    // displayed row across two bank wraps after the backlog drains.
    for(unsigned i=0;i<427*4*26;++i) {
        t.x=i/4%427;
        t.y=(254+i/(427*4))%263;
        t.ce_pix=i%4==3;
        t.pixel=t.ce_pix && t.x<320 && t.y<224;
        t.wait_req=i<427*4*8 || i%13<3;
        t.returned=wait==1;
        t.clk=0;
        t.eval();
        if (held) assert(t.req && t.address==held);
        held=t.req && t.wait_req ? t.address : 0;
        if (wait) --wait;
        if (t.req && !t.wait_req) {
            assert(!wait && !t.returned);
            ++reads;
            wait=4;
            unsigned row=(reads-1)/(40+names)/size;
            unsigned base=table+row*(512/size)*stride/8;
            t.data=0;
            if (t.address>=base && t.address<base+names) {
                // Assemble names as a host would write them. Cycle through
                // no flip, X, Y and both for each successive character.
                unsigned char_number=large ? 0x2000 : 0x2006;
                for (unsigned j=0;j<8;j+=stride) {
                    unsigned flip=((t.address-base)*8+j)/stride%4;
                    unsigned high=wide ? (flip<<14)|32 : 0x2000|(flip<<10)|(char_number&1023);
                    unsigned word=wide ? (high<<16)|char_number : high;
                    for (unsigned k=0;k<stride;++k) {
                        unsigned b=(word>>(8*(stride-1-k)))&255;
                        t.data|=uint64_t(b)<<(8*(j+k));
                    }
                }
            } else {
                // Distinct row data for each quadrant, with the upper
                // address bit set to catch a lost character supplement.
                unsigned start=large ? 0x6088000 : 0x6088018;
                assert(t.address>=start && t.address<start+size*size/8);
                unsigned line=t.address-start;
                for (unsigned j=0;j<8;++j) {
                    unsigned dot=(line/16*8+line%8)*size+(line/8%2)*8+j;
                    t.data|=uint64_t(dot)<<(8*j);
                }
            }
        }
        if (t.pixel && t.y<17) {
            unsigned u=(t.x%size)^((t.x&size)?size-1:0);
            unsigned v=(t.y%size)^((t.x&(2*size))?size-1:0);
            assert(t.dot==size*v+u && t.palette==2);
            assert(t.opaque==(t.dot!=0));
            assert(!t.missed);
        }
        edge();
    }
    assert(reads==26*(40+names));
    for(unsigned phase=0;phase<3;++phase) {
        t.reset=1;
        t.ce_pix=t.pixel=t.returned=0;
        edge();
        t.reset=0;
        t.ce_pix=t.wait_req=1;
        t.x=0;
        t.y=254;
        edge();
        t.x=1;
        edge();
        assert(t.req);
        const auto first=t.address;
        if(phase==2) {
            // Missing a real deadline must still trip the sticky flag.
            t.y=t.x=0;
            t.pixel=1;
            edge();
            assert(t.missed && t.req && t.address==first);
            continue;
        }
        if(phase==1) {
            t.wait_req=0;
            edge();
        }
        t.stopped=1;
        edge();
        t.stopped=0;
        for(unsigned n=0;n<19;++n) {
            edge();
            assert(t.req==(phase==0) && t.address==first);
        }
        t.wait_req=0;
        edge();
        assert(!t.req);
        t.returned=1;
        edge();
        t.returned=0;
        for(unsigned n=0;n<21;++n) {
            edge();
            assert(!t.req && !t.missed);
        }
        t.x=0;
        t.y=16;
        edge();
        t.x=1;
        edge();
        assert(t.req && t.address!=first);
    }
}
// Walk the full display with a scroll across the horizontal page
// boundary. All rows share a 512-word RAM and wrap within it.
static void check_packing(bool wide,unsigned fine) {
    Vfes_saturn_boot_cells t;
    const unsigned width=wide ? 352 : 320;
    const unsigned rows=wide ? 240 : 224;
    const unsigned clocks=(wide ? 455 : 427)*4;
    t.mode=wide ? 0x8011 : 0x8000;
    t.bgon=4;
    t.chctlb=2;
    t.pncn=0x8000;
    t.mpofn=t.plsz=0;
    t.mpabn=t.mpcdn=0x3e3e;
    t.scroll_x=480+fine;
    t.scroll_y=81;
    t.reset=1;
    t.stopped=t.wait_req=t.returned=t.ce_pix=t.pixel=0;
    auto edge=[&] {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    };
    auto dot=[](unsigned id,unsigned row,unsigned column) {
        return (id*17+row*5+column*3+13)&255;
    };
    edge();
    t.reset=0;
    unsigned wait=0,seen=0,reads=0,held=0;
    for(unsigned i=0;i<clocks*(rows+9);++i) {
        t.x=i/4%(clocks/4);
        t.y=(254+i/clocks)%263;
        t.ce_pix=i%4==3;
        t.pixel=t.ce_pix && t.x<width && t.y<rows;
        t.wait_req=i%83<7;
        t.returned=wait==1;
        t.clk=0;
        t.eval();
        assert(!t.missed);
        if(held) assert(t.req && t.address==held);
        held=t.req && t.wait_req ? t.address : 0;
        if(wait) --wait;
        if(t.req && !t.wait_req) {
            assert(!wait && !t.returned);
            wait=1+(reads++%18);
            assert(t.address>=0x6080000 && t.address<0x6090000);
            unsigned word=t.address-0x6080000;
            t.data=0;
            if(word>=0xf800) {
                unsigned map=word-0xf800;
                assert(map<1024);
                for(unsigned j=0;j<4;++j) {
                    unsigned name=((map>>7)<<12)|(((map*4+j)&511)*2);
                    t.data|=uint64_t((name>>8)|((name&255)<<8))<<(j*16);
                }
            } else {
                assert(word<4096);
                for(unsigned j=0;j<8;++j)
                    t.data|=uint64_t(dot(word>>3,word&7,j))<<(j*8);
            }
        }
        if(t.pixel) {
            unsigned u=(t.x+480+fine)&511,v=t.y+81;
            unsigned expected=dot(((v>>3)&7)*64+(u>>3),v&7,u&7);
            assert(t.dot==expected && t.palette==v/64);
            assert(t.opaque==(expected!=0));
            ++seen;
        }
        edge();
    }
    assert(!held && !wait && !t.req && !t.missed && seen==width*rows);
}
int main() {
    check_size(true,false);
    check_size(false,false);
    check_size(true,true);
    check_size(false,true);
    for(unsigned fine=0;fine<8;++fine) {
        check_packing(false,fine);
        check_packing(true,fine);
    }
    puts("PASS: NBG2 names, 8/16-dot characters, flips, transparency, interrupted reads and row buffer wrap");
}
