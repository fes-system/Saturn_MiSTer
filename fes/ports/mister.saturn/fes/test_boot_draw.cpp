// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_draw.h"
#include <cassert>
#include <cstdio>
#include <cstdint>
#include <vector>
#include <algorithm>

int main() {
    Vfes_saturn_boot_draw v;
    std::vector<unsigned> ram(262144);
    auto edge=[&] {
        v.clk=0;
        v.eval();
        v.clk=1;
        v.eval();
    };
    v.reset=1;
    v.start=v.abort_draw=v.swap=v.returned=v.stalled=0;
    v.erase_data=v.erase_start=0;
    v.erase_end=0x5080;
    edge();
    v.reset=0;
    auto run=[&] {
        unsigned delay=0, issued=0;
        v.start=1;
        edge();
        v.start=0;
        for(unsigned i=0;i<190000;++i) {
            v.returned=delay==1;
            v.stalled=i%5==1;
            v.eval();
            if(delay) --delay;
            if(v.request && !v.stalled) {
                assert(!delay && !v.returned && v.address>>16==0x606);
                unsigned base=(v.address&65535)*4;
                uint64_t data=0;
                for(int j=0;j<4;++j) {
                    auto w=ram[base+j];
                    data|=uint64_t(((w&255)<<8)|(w>>8))<<(16*j);
                }
                v.data=data;
                delay=1+(issued*7)%5;
                ++issued;
            }
            edge();
            if(v.done || v.fault) {
                v.returned=0;
                return issued;
            }
        }
        assert(false);
        return 0u;
    };
    auto sample=[&](unsigned x,unsigned y) {
        v.x=x;
        v.y=y;
        edge();
        return unsigned(v.sprite);
    };
    // Setup -> local origin -> solid quadrilateral -> drawing end.
    ram[0]=9;
    ram[10]=319;
    ram[11]=223;
    ram[16]=10;
    ram[22]=5;
    ram[23]=3;
    ram[32]=4;
    ram[34]=0xc0;
    ram[35]=0x801f;
    ram[38]=10; ram[39]=8;
    ram[40]=19; ram[41]=8;
    ram[42]=19; ram[43]=12;
    ram[44]=10; ram[45]=12;
    ram[48]=0x8000;
    assert(run()==16 && v.done && !v.fault && v.pointer==12);
    assert(!sample(15,11));
    v.swap=1;
    edge();
    v.swap=0;
    for(unsigned y=10;y<=16;y++) for(unsigned x=14;x<=25;x++) {
        unsigned c=x>=15 && x<=24 && y>=11 && y<=15 ? 0x801f : 0;
        assert(sample(x,y)==c);
    }
    // A skip with a jump over a bad command, then a flipped 8-bit sprite.
    ram[0]=0x5000;
    ram[1]=8;
    ram[16]=0xf;
    ram[32]=0x10;
    ram[34]=0x20;
    ram[35]=0x100;
    ram[36]=0x20;
    ram[37]=0x101;
    ram[38]=8;
    ram[39]=7;
    for(unsigned i=0;i<4;i++) ram[128+i]=0x0102+i*0x202;
    assert(run()==20 && v.done && !v.fault);
    v.swap=1;
    edge();
    v.swap=0;
    for(unsigned i=0;i<8;i++) assert(sample(13+i,10)==0x108-i);
    assert(sample(14,11)==0);
    // Two command slots, a texture at byte 0x100 and a 16-word table
    // at 0x300. Each run clears 32 x 4 dots on the drawing page.
    // The test oracle samples the source with integer division, independent
    // of the painter's incremental coordinates and memory handshakes.
    v.erase_data=0x2255;
    v.erase_end=0x803;
    unsigned tests=0;
    for(unsigned mode=0;mode<6;mode++) {
        for(unsigned dest:{3u,4u,8u,13u,16u}) {
            for(unsigned flags=0;flags<32;flags++) {
                bool flip_x=flags&1, flip_y=flags&2;
                bool ecd=flags&4, spd=flags&8, fast=flags&16;
                bool codes=!ecd && !(fast && dest<8);
                unsigned bank=mode==1 ? 0x63 : 0x5bc0;
                std::fill_n(ram.begin(),48,0);
                ram[0]=10;
                ram[16]=1|(flip_x?16:0)|(flip_y?32:0);
                ram[18]=(mode<<3)|(ecd?128:0)|(spd?64:0)|(fast?4096:0);
                ram[19]=bank;
                ram[20]=0x20;
                ram[21]=0x102;
                ram[26]=dest-1;
                ram[27]=1;
                ram[32]=0x8000;
                for(unsigned n=0;n<16;n++)
                    ram[0x180+n]=(n&1?0x8000:0) | 0x200 | ((n+flags)&63);
                std::fill_n(ram.begin()+128,16,0);
                unsigned end=mode<2 ? 15 : mode==5 ? 0x7fff : 255;
                // The first row contains two end markers on hidden source
                // samples at half size. The second row tests zero and bank
                // truncation, including byte codes whose low bits are zero.
                unsigned source[16]={1,end,2,end,3,4,5,6,0,9,10,11,12,13,14,7};
                if(mode>=2 && mode!=5) {
                    source[9]=0x40;
                    source[10]=0x80;
                    source[11]=0xbf;
                    source[12]=0xf1;
                }
                unsigned bits=mode<2 ? 4 : mode==5 ? 16 : 8;
                for(unsigned n=0;n<16;n++) {
                    if(mode==5 && source[n] && source[n]!=end) source[n]|=0x8000;
                    ram[128+n*bits/16]|=source[n]<<(16-bits-(n*bits%16));
                }
                run();
                assert(v.done && !v.fault && v.pointer==8);
                v.swap=1; edge(); v.swap=0;
                for(unsigned y=0;y<2;y++) {
                    unsigned markers=0,next=0;
                    for(unsigned x=0;x<dest;x++) {
                        unsigned tx=x*8/dest;
                        unsigned row=flip_y ? (1-y)*8 : y*8;
                        unsigned src=source[row+(flip_x ? 7-tx : tx)];
                        if(codes) while(next<=tx) {
                            markers+=source[row+(flip_x ? 7-next : next)]==end;
                            ++next;
                        }
                        unsigned expect=v.erase_data;
                        if (markers<2 && !(codes && src==end) && (spd || src)) {
                            unsigned n=mode==0?4:mode==2?6:mode==3?7:8;
                            unsigned mask=(1u<<n)-1;
                            expect=mode==5 ? src : mode==1 ? ram[0x180+src] :
                                   (bank&~mask)|(src&mask);
                        }
                        assert(sample(x,y)==expect);
                    }
                    assert(sample(dest,y)==v.erase_data);
                }
                tests++;
            }
        }
    }
    assert(tests==960);
    // All nine zoom points. Include the one-pixel case, odd and even
    // extents, four read directions and a nonzero signed local origin.
    v.erase_end=0x817;
    unsigned anchors=0;
    for(unsigned mx=1;mx<=3;++mx) for(unsigned my=1;my<=3;++my)
    for(unsigned dx:{0u,6u,9u}) for(unsigned dy:{0u,3u,4u})
    for(unsigned flip=0;flip<4;++flip) {
        std::fill_n(ram.begin(),48,0);
        ram[0]=10;
        ram[6]=0xfffc;
        ram[7]=3;
        ram[16]=1|(mx<<8)|(my<<10)|(flip<<4);
        ram[18]=(5<<3)|128;
        ram[20]=0x20;
        ram[21]=0x102;
        ram[22]=20;
        ram[23]=7;
        ram[24]=dx;
        ram[25]=dy;
        ram[32]=0x8000;
        for(unsigned n=0;n<16;n++) ram[128+n]=0xc000+n;
        run();
        assert(v.done && !v.fault);
        v.swap=1; edge(); v.swap=0;
        const unsigned ax=16-(mx-1)*dx/2, ay=10-(my-1)*dy/2;
        for(unsigned y=ay-1;y<=ay+dy+1;++y) for(unsigned x=ax-1;x<=ax+dx+1;++x) {
            unsigned expect=v.erase_data;
            if(x-ax<=dx && y-ay<=dy) {
                unsigned u=8*(x-ax)/(dx+1), w=2*(y-ay)/(dy+1);
                expect=0xc000+(flip&1?7-u:u)+8*(flip&2?1-w:w);
            }
            assert(sample(x,y)==expect);
        }
        ++anchors;
    }
    assert(anchors==324);
    // Both the local origin and the system clip persist across lists.
    // Clear the zoom test's offset before drawing in absolute coordinates.
    std::fill_n(ram.begin(),32,0);
    ram[0]=10;
    ram[16]=0x8000;
    assert(run()==8 && v.done && !v.fault);
    v.swap=1; edge(); v.swap=0;
    // Cover both physical pages and every column boundary. The oracle
    // evaluates the endpoint interpolation directly with integer division.
    // Vertex A is at (248,3) and C at (351,11).
    v.erase_end=(44u<<9)|15;
    auto mix=[](int a,int b,int i,int steps) {
        int delta=(std::abs(a-b)*i+steps/2)/steps;
        return a>b ? a-delta : a+delta;
    };
    for(unsigned flags:{0u,1u,2u,3u,4u,6u,7u,0x8000u})
    for(unsigned width:{320u,352u}) for(unsigned bg:{0x0e2au,0x97e1u}) {
        v.erase_data=bg;
        std::fill_n(ram.begin(),48,0);
        ram[0]=9;
        ram[10]=width-1;
        ram[11]=223;
        ram[16]=4;
        ram[18]=0xc0|flags;
        ram[19]=0xe60a;
        ram[22]=ram[28]=248;
        ram[24]=ram[26]=351;
        ram[23]=ram[25]=3;
        ram[27]=ram[29]=11;
        ram[30]=0x60;
        ram[32]=0x8000;
        ram[0x180]=0x41e0;
        ram[0x181]=0x127f;
        ram[0x182]=0x0097;
        ram[0x183]=0x7ff0;
        assert(run()==12+unsigned(bool(flags&4)) && v.done && !v.fault);
        v.swap=1; edge(); v.swap=0;
        for(unsigned y=2;y<=12;y++) for(unsigned x=247;x<352;x++) {
            unsigned expect=bg;
            if(x>=248 && x<width && y>=3 && y<=11) {
                expect=0x8000;
                for(int bit=0;bit<=10;bit+=5) {
                    auto component=[&](int i) {return int((ram[0x180+i]>>bit)&31);};
                    int l=mix(component(0),component(3),y-3,8);
                    int r=mix(component(1),component(2),y-3,8);
                    int level=flags&4 ? mix(l,r,x-248,103) : 16;
                    int src=std::max(0,std::min(31,int((ram[19]>>bit)&31)+level-16));
                    int prior=(bg>>bit)&31;
                    if(flags==2 || flags==6) src/=2;
                    if((flags==3 || flags==7) && (bg&0x8000)) src=(src+prior)/2;
                    if(flags==1) src=prior/2;
                    if(flags==0x8000) src=prior;
                    expect|=src<<bit;
                }
                if(flags==1 && !(bg&0x8000)) expect=bg;
            }
            unsigned actual=sample(x,y);
            if(actual!=expect) std::fprintf(stderr,
                "mode %04x background %04x width %u at %u,%u read %04x expected %04x\n",
                flags,bg,width,x,y,actual,expect);
            assert(actual==expect);
        }
    }
    ram[16]=0;
    ram[18]=6<<3;
    run();
    assert(v.fault && !v.done);
    v.reset=1; edge(); v.reset=0;
    ram[0]=0x7000;
    assert(run()==4 && v.fault && !v.done);
    puts("PASS: VDP1 links, clips, 960 textures, 324 zoom draws, Gouraud, blend, MSB and shadow");
}
