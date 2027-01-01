// SPDX-License-Identifier: GPL-3.0-or-later
// Independent byte-addressed backing store shared by both clients.
#include "Vfes_saturn_boot_fx_port.h"
#include <array>
#include <cassert>
#include <cstdint>
#include <cstdio>

int main() {
    Vfes_saturn_boot_fx_port t;
    std::array<uint8_t,524288> mem{};
    unsigned seed=0x5ca0;
    auto random=[&] {
        seed=1664525u*seed+1013904223u;
        return seed^(seed>>13);
    };
    for(auto &b:mem) b=random();
    auto load=[&](unsigned word) {
        uint64_t value=0;
        for(int b=7;b>=0;--b)value=(value<<8)|mem[word*8+b];
        return value;
    };
    auto edge=[&] {
        t.clk=1;t.eval();
        t.clk=0;t.eval();
    };
    t.reset=1; t.flush=t.request=t.main_read=t.main_write=t.response=t.wait_word=0;
    edge(); t.reset=0;
    bool held=false, held_write=false, outstanding=false;
    uint64_t held_value=0;
    unsigned held_address=0,held_mask=0,delay=0,waiting=0;
    unsigned drive=0, fetched=0, updated=0, granted=0, collisions=0, stalls=0, aborted=0;
    uint64_t physical=0;
    constexpr unsigned base=0x60a0000;
    auto cycle=[&] {
        t.response=delay==1;
        t.result=physical;
        t.wait_word=delay!=0 || (random()%5==0);
        t.eval();
        if (held) {
            assert(t.read_word || t.write_word);
            assert(t.write_word==held_write && t.address==held_address);
            if(held_write) assert(t.data==held_value && t.mask==held_mask);
            ++stalls;
        }
        assert(!t.read_word || !t.write_word);
        assert(!t.main_return || (outstanding && t.response));
        if(t.main_return) {
            assert(physical==load(waiting));
            outstanding=false;
        }
        if(delay) --delay;
        bool command=(t.read_word || t.write_word);
        bool host=(t.main_read || t.main_write) && !t.main_wait;
        bool finish=t.ready;
        if(finish) {
            assert(t.request && !t.flush);
            if(!t.store) {
                unsigned i=t.location*2;
                assert(t.returned==((mem[i]<<8)|mem[i+1]));
                ++fetched;
            } else {
                ++updated;
                assert(command && t.write_word && !host && !t.wait_word);
                assert(t.mask==(3u<<((t.location&3)*2)));
                assert(t.address==base+t.location/4);
                assert(uint8_t(t.data)==t.payload>>8 && uint8_t(t.data>>8)==uint8_t(t.payload));
            }
        }
        if(host) {
            assert(command && t.address==t.main_address && !t.wait_word);
            assert(t.main_write==t.write_word);
            if(t.main_read) {
                assert(!outstanding);
                outstanding=true;
                waiting=t.main_address&65535;
            } else {
                assert(t.main_data==t.data && t.main_mask==t.mask);
                if(t.request && (t.location>>2)==(t.address&65535)) ++collisions;
            }
            ++granted;
        }
        if(command && !t.wait_word) {
            assert(t.address>=base && t.address<base+65536);
            unsigned word=t.address&65535;
            if(t.read_word) {
                assert(!delay);
                if(!host)++drive;
                physical=load(word);
                delay=1+random()%31;
            } else for(unsigned n=0;n<8;n++) {
                if(t.mask>>n&1)mem[8*word+n]=t.data>>(8*n);
            }
        }
        held=command && t.wait_word;
        held_write=t.write_word; held_value=t.data;
        held_address=t.address; held_mask=t.mask;
        edge();
        if(host)t.main_read=t.main_write=0;
        if(finish||t.flush)t.request=0;
        t.flush=0;
    };
    // Sequential taps give precisely three hits per four reads. A
    // partial CPU store between adjacent taps must invalidate the line.
    for(unsigned n=0;n<1024;n++) {
        t.request=1;t.store=0;t.location=1023-n;
        do cycle();while(t.request);
    }
    assert(drive==256);
    t.main_address=base;t.main_data=0x42;t.main_mask=1;t.main_write=1;
    while(t.main_write)cycle();
    t.request=1;t.location=0;
    while(t.request)cycle();
    assert(drive==257);
    // Keep both clients active. Request cancellation must drain a
    // previously presented transaction, including held writes.
    for(unsigned i=0;i<240000;i++) {
        if(!t.request) {
            t.request=1;
            t.location=(i%7==0)?(random()&0x3ffff):((1023-i/5)&1023);
            t.payload=random();
            t.store=random()%5==0;
        }
        if(!outstanding && !t.main_read && !t.main_write) {
            t.main_address=base+(random()%2?t.location/4:random()%65536);
            t.main_mask=random()|1;
            t.main_data=(uint64_t(random())<<32)|random();
            t.main_write=random()%3==0;
            t.main_read=!t.main_write;
        }
        if(random()%201==0) {t.flush=1;++aborted;}
        cycle();
    }
    for(unsigned n=0;n<120;n++)cycle();
    assert(!delay && !held && !outstanding && !t.request && !t.main_read && !t.main_write);
    assert(fetched>4000 && updated>500 && collisions>300 && stalls>500 && aborted>500);
    std::printf("PASS: %u effect reads, %u stores, %u host operations, %u collisions and %u flushes\n",
                 fetched,updated,granted,collisions,aborted);
}
