// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_rotation.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <array>

int main() {
    Vfes_saturn_boot_rotation v;
    auto edge=[&] {
        v.clk=0; v.eval();
        v.clk=1; v.eval();
        v.clk=0; v.eval();
    };
    v.reset=1;
    v.loaded=v.enabled=v.cpu_wait=v.cpu_write=v.ce_pix=v.returned=v.stalled=0;
    v.stopped=v.solid=1;
    v.x=v.y=0;
    v.plane=27;
    v.rpta=0x3ffbe; // odd 32-bit lane, crosses a word and a cache line
    edge();
    v.reset=0;
    for(unsigned i=0;i<16384;i++) edge();
    v.loaded=1;
    v.stopped=0;
    // Load strips with independent byte masks. The high byte of every
    // eighth strip remains at its cleared value.
    auto colour=[](unsigned row, unsigned col) {
        return col==7 && !(row&7) ? 0u : (row*37+col*13+(row>>6))&255u;
    };
    auto strip=[](unsigned row, unsigned col) {
        return (row*37+col*13+(row>>6))&255u;
    };
    v.cpu_write=1;
    for(unsigned row=0;row<16384;row++) {
        v.cpu_address=0x6088000+row;
        v.cpu_mask=0x55;
        v.cpu_wdata=0;
        for(unsigned k=0;k<8;k++) v.cpu_wdata|=uint64_t(strip(row,k))<<(k*8);
        edge();
        v.cpu_mask=(row&7)?0xaa:0x2a;
        edge();
        v.cpu_wdata=~v.cpu_wdata;
        v.cpu_wait=1;
        edge();
        v.cpu_wait=0;
        v.cpu_address=0x6084000+row;
        edge();
    }
    v.cpu_write=0;
    v.enabled=1;
    auto tile=[](unsigned place) {return (place*43+511)&2047u;};
    auto bank=[](unsigned place) {return (place>>2)&7;};
    auto name=[&](unsigned i) {
        uint32_t a=((i&3)<<14)|(bank(i)<<4);
        uint32_t b=0x2000+2*tile(i);
        return __builtin_bswap32((a<<16)|b);
    };
    // Units of 1/1024, with signed deltas, movement and off-centre
    // translations. The reference transforms each point from scratch.
    unsigned checked=0;
    auto screen=[&](int a, int b, int c, int d, int e, int f, bool unit) {
        const int xs=-8195, ys=1040, zs=1024, cx=-259, cy=501, cz=35;
        const int mx=513*1024-7, my=-131*1024+15;
        const int dx=1023, dy=-23, dxs=-14, dys=1019;
        std::array<unsigned,21> param{};
        unsigned p=0;
        for(int k: {xs,ys,zs,dxs,dys,dx,dy,a,b,c,d,e,f}) param[p++]=unsigned(k)<<6;
        param[13]=0xffdd003f;
        param[14]=0x10000000;
        param[15]=(unsigned(cx)<<16)|(unsigned(cy)&65535);
        param[16]=unsigned(cz)<<16;
        param[17]=unsigned(mx)<<6;
        param[18]=unsigned(my)<<6;
        param[19]=unit ? 65536 : 65535;
        param[20]=65536;
        unsigned reads=0, wait=0, now=0;
        uint64_t value=0;
        bool held=false;
        unsigned previous=0;
        for(unsigned y=241;y<=262;y++) for(unsigned x=0;x<427;x++) {
            v.x=x;v.y=y;
            for(unsigned k=0;k<4;k++) {
                v.ce_pix=k==3;
                v.stalled=++now%7==0;
                v.returned=wait==1;
                v.data=value;
                v.eval();
                if(held) assert(v.request && v.address==previous);
                held=v.request && v.stalled;
                previous=v.address;
                if(wait) {
                    assert(!v.request);
                    wait--;
                } else if(v.request && !v.stalled) {
                    if(reads<2048) {
                        assert(v.address==0x6080000u+(v.plane<<11)+reads);
                        value=uint64_t(name(2*reads+1))<<32 | name(2*reads);
                    } else {
                        unsigned i=reads-2048, q=(v.rpta>>1)+i;
                        assert(i<param.size() && y>=258);
                        assert(v.address==0x6080000u+(q>>1));
                        value=uint64_t(__builtin_bswap32(param[i]))<<((q&1)*32);
                    }
                    wait=reads%8==0 ? 37 : 1;
                    reads++;
                }
                edge();
                assert(!v.missed);
            }
        }
        assert(!held && !wait && reads==2069);
        v.stalled=v.returned=0;
        for(unsigned y=0;y<240;y++) for(unsigned x=0;x<=360;x++) {
            v.x=x;v.y=y;
            v.ce_pix=0;
            edge(); edge(); edge();
            v.ce_pix=1;
            v.eval();
            if(x<352) {
                int64_t xx=xs+dx*int(x)+dxs*int(y)-cx*1024;
                int64_t yy=ys+dy*int(x)+dys*int(y)-cy*1024;
                int64_t zz=zs-cz*1024;
                unsigned u=uint64_t(a*xx+b*yy+c*zz+(cx*1024LL+mx)*1024)>>20&511;
                unsigned w=uint64_t(d*xx+e*yy+f*zz+(cy*1024LL+my)*1024)>>20&511;
                unsigned n=(w/8)*64+u/8;
                unsigned row=8*tile(n)+((w&7)^(n&2 ? 7 : 0));
                unsigned col=(u&7)^(n&1 ? 7 : 0);
                assert(v.palette==bank(n) && v.dot==colour(row,col));
                assert(bool(v.opaque)==(unit && (v.solid || v.dot)));
                assert(!v.missed && !v.request);
                checked++;
            }
            edge();
        }
    };
    screen(1024,0,0,0,1024,0,true);
    v.solid=0;
    screen(0,-1024,0,1024,0,0,true);
    screen(-913,481,147,482,911,-511,true);
    screen(1024,0,0,0,1024,0,false);
    // A deadline while a request is stalled cannot release or change it.
    v.x=0;v.y=241;v.ce_pix=v.stalled=1;edge();
    assert(v.request);
    unsigned last=v.address;
    v.x=360;v.y=262;edge();
    assert(v.missed && !v.opaque && v.request && v.address==last);
    v.ce_pix=v.stalled=0;edge();
    assert(!v.request);
    v.returned=1;edge();
    v.returned=0;edge();
    assert(!v.request && v.missed && !v.opaque);
    v.stopped=1;edge();
    assert(!v.missed && !v.opaque);
    v.stopped=0;v.enabled=0;v.x=0;v.y=241;v.ce_pix=1;edge();
    assert(!v.request);
    v.enabled=1;edge();
    assert(v.request);
    v.ce_pix=0;edge();
    v.stopped=1;edge();
    assert(!v.request && !v.opaque);
    v.stopped=0;v.returned=1;edge();
    assert(!v.request && !v.missed && !v.opaque);
    std::printf("PASS: RBG0 signed matrix, byte lanes, flips, deadlines and %u dots\n",checked);
}
