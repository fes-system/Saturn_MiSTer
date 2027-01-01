// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_video_cache.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <initializer_list>

int main() {
    Vfes_saturn_video_cache c;
    auto edge=[&] {
        c.clk=0;
        c.eval();
        c.clk=1;
        c.eval();
    };
    c.reset=1;
    edge();
    c.reset=0;
    constexpr unsigned planes=0x6080000, patterns=0x6060000, work=0x6040000;
    auto read=[&](unsigned location, unsigned words, uint64_t expected) {
        c.req_read=1;
        c.req_address=location;
        c.busy=1;
        c.eval();
        if (words) {
            assert(c.read_word && c.stalled && !c.response);
            assert(c.address==location-(location%words) && c.burst==words);
            edge();
            c.busy=0;
            c.eval();
            assert(c.read_word && !c.stalled);
        } else {
            assert(!c.stalled && !c.read_word && !c.response);
        }
        edge();
        c.req_read=0;
        c.req_address=work;
        for (unsigned i=0;i<words;++i) {
            c.eval();
            assert(!c.response);
            edge();
            c.returned=1;
            c.read_data=expected-location%words+i;
            c.eval();
            assert(c.response==(i+1==words));
            if (c.response) assert(c.data==expected);
            edge();
            c.returned=0;
        }
        if (!words) {
            c.eval();
            assert(c.response && c.data==expected);
            edge();
        }
        c.busy=0;
        c.eval();
        assert(!c.response);
    };
    // Exercise every initial offset, including a request for the final beat.
    for (unsigned i=0;i<8;i++) {
        unsigned base=planes+8*i;
        read(base+i,8,base+i);
        for (unsigned k=0;k<8;k++) read(base+k,0,base+k);
    }
    // A masked write to one word drops the full strip. Keep the command
    // stable until it is accepted. A different set stays live.
    c.req_address=planes+6;
    c.req_write=1;
    c.busy=1;
    edge();
    assert(c.write_word && c.stalled && c.burst==1 && c.address==planes+6);
    c.busy=0;
    edge();
    c.req_write=0;
    read(planes+11,0,planes+11);
    read(planes+6,8,0x0102aa06);
    read(planes+6,0,0x0102aa06);
    read(patterns,8,0x1010);
    read(planes,0,0x0102aa00);
    // Same cache index, different high address and video bank.
    read(patterns+512,8,0x2110);
    read(planes,8,0x0102aa00);
    // All four offsets in a processor line, all seven-bit indices and
    // every physical window. Tile lookups must survive these fills.
    unsigned fills=0;
    for (unsigned bank : {0x6000000u,0x6020000u,0x6030000u,work,0x6050000u}) {
        for (unsigned n=0;n<128;++n) {
            unsigned base=bank+4*n;
            unsigned first=base+(n&3);
            unsigned store=base+((n>>2)&3);
            read(first,4,first);
            for (unsigned j=0;j<4;++j) read(base+j,0,base+j);
            c.req_write=1;
            c.req_address=store;
            c.busy=1;
            edge();
            assert(c.write_word && c.stalled && c.burst==1 && c.address==store);
            c.busy=0;
            edge();
            c.req_write=0;
            read(base,4,base+0x101);
            for (unsigned j=3;j>0;--j) read(base+j,0,base+0x101+j);
            fills+=2;
        }
        read(planes,0,0x0102aa00);
    }
    // Same index as work+0, but a different page. A store to the
    // evicted line must not invalidate the current one.
    read(work,4,0x456);
    read(work+0x204,4,0x789);
    c.req_write=1;
    c.req_address=work;
    edge();
    c.req_write=0;
    read(work+0x207,0,0x78c);
    read(work+1,4,0x124);
    // Never cache these spaces or a high address sharing the same
    // low tag bits, even when it would match a valid line.
    for (unsigned raw : {0x6010001u,0x6070001u,0x6090001u,0x60a0001u,0x60b0001u,0x60c0001u}) {
        read(raw,1,123);
        read(raw,1,456);
    }
    read(work+1,0,0x124);
    c.reset=1;
    edge();
    c.reset=0;
    read(planes,8,0x9999);
    read(work+1,4,0x789);
    // The highest word in each aperture still uses a wholly contained burst.
    for (unsigned last : {0x600ffffu,0x603ffffu,0x605ffffu}) {
        read(last,4,last);
        for (unsigned j=0;j<4;++j) read(last-j,0,last-j);
    }
    // Present the next request while a fill is in progress. A reset on
    // any beat, including the final one, must leave no usable entry.
    // Without reset the next word must hit on the first unblocked cycle.
    for (unsigned length : {4u,8u}) {
        unsigned base=(length==4 ? work : patterns)+0x2340;
        for (unsigned stop=0;stop<=length;++stop) {
            c.reset=1;
            edge();
            c.reset=0;
            c.req_address=base+1;
            c.req_read=1;
            c.eval();
            assert(!c.stalled && c.read_word && c.burst==length && c.address==base);
            edge();
            c.req_address=base;
            for (unsigned n=0;n<length;++n) {
                c.eval();
                assert(c.stalled && !c.read_word && !c.response);
                edge();
                c.reset=n==stop;
                c.returned=1;
                c.read_data=0x456700+n;
                c.eval();
                assert(c.stalled && !c.read_word && !c.write_word);
                if (!c.reset) {
                    assert(c.response==(n+1==length));
                    if (c.response) assert(c.data==0x456701);
                }
                edge();
                c.returned=0;
                if (c.reset) break;
            }
            c.reset=0;
            c.eval();
            assert(!c.stalled && !c.response && c.read_word==(stop!=length));
            if (stop==length) read(base,0,0x456700);
            else read(base,length,0x765400);
        }
    }
    std::printf("PASS: burst offsets, gaps, write invalidation, aliases, reset on each beat and %u processor line fills\n",fills);
}
