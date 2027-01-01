// SPDX-License-Identifier: GPL-3.0-or-later
// Independent primary and sound masters. Simulate delayed acceptance,
// byte writes, outstanding reads, and a competing request during a stall.
#include "Vfes_saturn_sound_port.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

int main() {
    Vfes_saturn_sound_port t;
    t.reset=1;
    t.main_read=t.main_write=t.request=t.response=0;
    t.wait_word=0;
    auto edge=[&] {
        t.clk=0;
        t.eval();
        t.clk=1;
        t.eval();
    };
    edge();
    t.reset=0;
    uint32_t rng=0x5168;
    auto rand=[&] {
        rng ^= rng<<13;
        rng ^= rng>>17;
        rng ^= rng<<5;
        return rng;
    };
    unsigned pending=0, delay=0, acks=0, forwards=0, replies=0;
    unsigned first=0, second=0, collisions=0, consecutive=0;
    bool held=false, held_write=false, last=false;
    unsigned held_addr=0, held_mask=0;
    uint64_t held_data=0, reply=0;
    for (unsigned tick=0;tick<60000;tick++) {
        if (tick<59500 && !t.main_read && !t.main_write && pending!=1 && rand()%3) {
            t.main_read=rand()&1;
            t.main_write=!t.main_read;
            t.main_address=0x6000000+(rand()&0x7ffff);
            t.main_mask=(rand()%255)+1;
            t.main_data=uint64_t(rand())<<32|rand();
        }
        if (tick<59500 && !t.request && rand()%3) {
            t.request=1;
            t.wr=rand()&1;
            t.addr=rand()&0x3ffff;
            t.lanes=rand()%3+1;
            t.wdata=rand()&65535;
        }
        t.wait_word=rand()%5<2;
        t.response=pending && --delay==0;
        t.result=reply;
        t.clk=0;
        t.eval();
        bool m=t.main_read || t.main_write;
        bool sent=t.read_word || t.write_word;
        assert(!(t.read_word && t.write_word));
        assert(sent==(!pending && (m || t.request)));
        if (held) {
            assert(sent && held_write==t.write_word && t.address==held_addr);
            assert(t.mask==held_mask && t.data==held_data);
        }
        held=sent && t.wait_word;
        held_write=t.write_word;
        held_addr=t.address;
        held_mask=t.mask;
        held_data=t.data;
        bool audio=sent && t.address>=0x60a0000;
        bool accepted=sent && !t.wait_word;
        bool done=accepted && audio && t.wr;
        assert(bool(t.main_return)==bool(t.response && pending==1));
        assert(bool(t.done)==(done || (t.response && pending==2)));
        assert(!(m && !t.main_wait) || (accepted && !audio));
        if (sent && audio) {
            assert(t.request && bool(t.wr)==bool(t.write_word));
            assert(t.address==0x60a0000u+(t.addr>>2));
            unsigned strobes=((t.lanes&1)<<1)|(t.lanes>>1);
            assert(t.mask==(strobes<<((t.addr%4)*2)));
            for(unsigned k=0;k<8;k++)
                assert(uint8_t(t.data>>(8*k))==uint8_t(t.wdata>>((1-k%2)*8)));
        } else if (sent) {
            assert(m && t.main_address==t.address && t.write_word==t.main_write);
            assert(t.main_data==t.data && t.main_mask==t.mask);
        }
        if (t.response && pending==2) {
            unsigned part=(reply>>(16*(t.addr&3)))&65535;
            assert(t.rdata==uint16_t(part>>8|part<<8));
        }
        bool complete=t.done;
        if (t.response) {
            pending=0;
            ++replies;
        }
        if (accepted) {
            if (t.request && m) {
                ++collisions;
                consecutive=last==audio ? consecutive+1 : 1;
                // A competing request can arrive while a grant is locked.
                assert(consecutive<=2);
            } else consecutive=0;
            last=audio;
            if (audio) ++second; else ++first;
            if (t.read_word) {
                pending=audio ? 2 : 1;
                delay=rand()%17+1;
                reply=uint64_t(rand())<<32|rand();
                ++forwards;
            }
        }
        edge();
        if (accepted && !audio) t.main_read=t.main_write=0;
        if (complete) {
            t.request=0;
            ++acks;
        }
    }
    assert(!pending && !held && !t.request && !t.main_read && !t.main_write);
    assert(first>3000 && second>3000 && collisions>3000 && forwards==replies && acks==second);
    printf("PASS: %u SH-2 and %u sound CPU transfers, %u delayed replies and %u contended grants\n",
           first,second,replies,collisions);
}
