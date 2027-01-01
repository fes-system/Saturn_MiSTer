// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_fetch.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_boot_fetch t;
    unsigned peak=0, pages=0, audio=0, latest=0, writes=0, loads=0;
    for (unsigned phase=0;phase<36;++phase) {
        auto edge=[&] { t.clk=1; t.eval(); t.clk=0; t.eval(); };
        t.reset=1;
        edge();
        t.reset=0;
        // A 2048-word scanout burst, concurrent upstream operations,
        // and eight missed sample-cache lookups per audio interval.
        enum Owner { NONE, CPU, PAGE, PCM };
        Owner owner=NONE;
        unsigned due=0, seen=0, left=0, seq=0, stamp=0, start=0, address=0;
        bool held=false, store=false;
        for (unsigned cycle=1;cycle<53000;++cycle) {
            if (cycle%608==phase+1) {
                assert(!left);
                start=cycle;
                left=8;
            }
            t.bus_wait=(cycle+phase)%23<3;
            t.bus_return=owner!=NONE && cycle==due;
            t.raster_req=cycle>=5+phase && seen<2048 && owner!=PAGE;
            t.raster_address=0x6080000+seen;
            t.pcm_request=left && owner!=PCM;
            t.pcm_address=0x60a0000+left;
            t.arb_read=owner!=CPU && seq%3!=0;
            t.arb_write=owner!=CPU && seq%3==0;
            t.arb_address=0x6040000+seq;
            t.eval();
            if (held) assert((t.bus_read || t.bus_write) && address==t.bus_address && store==t.bus_write);
            held=(t.bus_read || t.bus_write) && t.bus_wait;
            address=t.bus_address;
            store=t.bus_write;
            assert(!(t.bus_read && t.bus_write));
            assert(t.arb_return==(t.bus_return && owner==CPU));
            assert(t.raster_return==(t.bus_return && owner==PAGE));
            assert(t.pcm_return==(t.bus_return && owner==PCM));
            if (owner!=NONE) assert(!t.bus_read && !t.bus_write);
            bool a=(t.arb_read || t.arb_write) && !t.arb_wait;
            bool b=t.raster_req && !t.raster_wait;
            bool c=t.pcm_request && !t.pcm_wait;
            assert(a+b+c==int((t.bus_read || t.bus_write) && !t.bus_wait));
            if (t.bus_return) {
                if (owner==PAGE && ++seen==2048) {
                    assert(cycle<50000);
                    ++pages;
                    if(cycle>latest) latest=cycle;
                }
                if (owner==PCM) {
                    assert(cycle-stamp<=35 && cycle-start<608);
                    --left;
                    ++audio;
                    if (!left && cycle-start>peak) peak=cycle-start;
                }
                owner=NONE;
            }
            if (a) {
                assert(address==t.arb_address && store==t.arb_write);
                ++seq;
                if (store) ++writes;
                else {
                    ++loads;
                    owner=CPU;
                    due=cycle+7+cycle%20;
                }
            } else if (b) {
                assert(address==t.raster_address && !store);
                owner=PAGE;
                // A miss fetches the complete strip. Seven local
                // responses follow at a cycle each.
                due=cycle+(seen%8==0 ? 34+phase%6 : 1);
            } else if (c) {
                assert(address==t.pcm_address && !store);
                owner=PCM;
                stamp=cycle;
                due=cycle+26+cycle%6;
            }
            edge();
        }
        assert(seen==2048 && seq>100);
    }
    assert(pages==36 && audio>24000 && loads && writes);
    std::printf("PASS: %u scanout bursts and %u PCM reads, latest burst %u cycles, slowest group %u cycles\n",
                pages,audio,latest,peak);
}
