// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_audio_queue.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

int main() {
    Vfes_saturn_boot_audio_queue t;
    unsigned submitted=0, ordered=0, delay=0, late=0;
    bool overload=false;
    auto word=[](unsigned n){ return uint16_t(0x390d*n+17); };
    auto edge=[&](bool tick){
        t.clk=0;
        t.tick=tick;
        t.busy=delay!=0;
        t.mixed_left=word(ordered);
        t.mixed_right=word(ordered)^0x9696;
        t.eval();
        bool go=t.start;
        assert(!(go && t.busy));
        t.clk=1;
        t.eval();
        if(t.reset) {
            submitted=ordered=delay=0;
            assert(!go && !t.late && !t.left && !t.right);
            return;
        }
        if(delay) --delay;
        if(tick) ++submitted;
        if(go) {
            ++ordered;
            assert(ordered<=submitted);
            // Most mixes are short. A pair of successive misses starts
            // once per 47 samples. Include a same-cycle finish and start.
            delay=overload?160:ordered%47==0?81:ordered%47==1?29:ordered%13+1;
        }
        if(t.late) ++late;
        if(!overload) {
            assert(!t.late);
            if(submitted<=3) assert(t.left==0 && t.right==0);
            else {
                assert(t.left==word(submitted-3));
                assert(t.right==(word(submitted-3)^0x9696));
            }
        }
    };
    for(unsigned n=0;n<12;n++) {
        t.reset=1;
        edge(n&1);
        t.reset=0;
        for(unsigned i=0;i<32*3000+n;++i) edge(i%32==0);
        assert(ordered<=submitted && submitted-ordered<=2);
    }
    t.reset=1;
    edge(false);
    t.reset=0;
    overload=true;
    for(unsigned i=0;i<32*16;++i) edge(i%32==0);
    assert(late>0 && t.late);
    t.reset=1;
    edge(false);
    std::puts("PASS: stereo queue cadence and order through 36000 ticks, back-to-back stalls, overload and reset");
}
