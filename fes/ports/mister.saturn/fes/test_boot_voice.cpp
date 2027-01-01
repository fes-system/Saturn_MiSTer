// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_boot_voice.h"
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <initializer_list>

struct Mixer {
    Vfes_saturn_boot_voice t;
    uint32_t settings[32][8]={};
    unsigned clocks=0, reads=0, age=0, held=0;
    unsigned sends=0, bus=0, amplitude=0;
    bool jitter=true;
    int16_t pcm=0x4560;
    unsigned reply[6]={};
    bool valid=false;
    void edge() {
        t.clk=0;
        t.slot_valid=valid;
        for(unsigned n=0;n<6;n++) t.slot_data[n]=reply[n];
        t.ready=0;
        t.eval();
        valid=t.slot_read && (!jitter || (clocks%17)>3);
        if(valid) for(unsigned n=0;n<6;n++) reply[n]=settings[t.slot_address][n];
        if(t.fetch) {
            if(!age) held=t.byte_address;
            assert(held==t.byte_address);
            ++age;
            if(!jitter || age>=1+(reads*7)%29) {
                t.ready=1;
                t.value=uint16_t(pcm);
                reads++;
                age=0;
            }
        } else assert(!age);
        t.eval();
        if (t.send) {
            ++sends;
            bus=t.send_number;
            amplitude=t.contribution;
        }
        t.clk=1;
        t.eval();
        clocks++;
    }
    void reset() {
        t.reset=1;
        t.keys=t.monitor=t.sample=0;
        t.fm_busy=t.displacement=0;
        t.effect_active=t.effect_left=t.effect_right=0;
        sends=0;
        t.master=15;
        valid=false;
        age=reads=0;
        edge();
        t.reset=0;
        edge();
        assert(!t.left && !t.right && !t.active && !t.overrun && !t.position);
    }
    void voice(unsigned slot, unsigned a, unsigned cfg=0x20, unsigned begin=0, unsigned end=65535,
               unsigned pitch=0, unsigned output=0xe000) {
        auto &r=settings[slot];
        r[0]=(cfg<<16)|a;
        r[1]=(begin<<16)|end;
        r[2]=0x001f3c1f;
        r[3]=0x01000000;
        r[4]=pitch<<16;
        r[5]=output;
    }
    void tick() {
        unsigned start=clocks;
        t.sample=1;
        edge();
        t.sample=0;
        assert(t.active);
        while(t.active) {
            assert(clocks-start<608);
            edge();
        }
        assert(!t.overrun);
    }
    void check(int l, int r) {
        tick();
        if(int16_t(t.left)!=l || int16_t(t.right)!=r)
            std::fprintf(stderr,"clock %u actual %d %d expected %d %d\n",clocks,int16_t(t.left),int16_t(t.right),l,r);
        assert(int16_t(t.left)==l && int16_t(t.right)==r);
    }
};
int main() {
    Mixer b;
    auto &t=b.t;
    b.reset();
    b.check(0,0);
    // A wet-only voice goes to exactly one MIXS bus. A pending
    // effect return keeps the current dry sum until both are ready.
    for (unsigned n=0;n<16;n++) for (unsigned level=0;level<8;level++) {
        b.reset();
        b.pcm=(n&1)?-10001:10001;
        b.voice(0,0,0x20,0,65535,0,((n<<3)|level)<<16);
        t.keys=1;
        b.check(0,0);
        assert(b.sends==(level!=0));
        if (level) {
            assert(b.bus==n);
            assert(b.amplitude==unsigned(((int(b.pcm)*16)>>(7-level))&0xfffff));
        }
    }
    b.reset();
    b.pcm=0x4560;
    b.voice(0,0);
    t.keys=1;
    t.effect_active=1;
    t.sample=1;
    b.edge();
    t.sample=0;
    for(int i=0;i<320;i++) {b.edge();assert(t.active && !t.left && !t.right);}
    t.effect_active=0;t.effect_left=1234;t.effect_right=0x400000-4321;
    b.edge();
    assert(!t.active && t.left==b.pcm+1234 && t.right==b.pcm-4321);
    b.reset();
    for(unsigned n=0;n<32;n++) {
        b.voice(n,0x40180+2*n);
        t.keys=1u<<n;
        b.check(b.pcm,b.pcm);
        assert(b.held==0x40180+2*n);
        b.check(b.pcm,b.pcm);
        assert(b.held==0x40182+2*n);
        t.keys=0;
        b.check(0,0);
    }
    b.reset();
    b.voice(0,0x7fffe,0x30,1,4);
    t.keys=1;
    b.pcm=int16_t(0x82a1);
    for(unsigned a:{0x7fffeu,0x7ffffu,0u,1u,0x7ffffu,0u,1u}) {
        int16_t expected=a&1?int16_t(0xa100):int16_t(0x8200);
        b.check(expected,expected);
        assert(b.held==a);
    }
    b.reset();
    b.voice(31,2,0,0,3);
    t.keys=1u<<31;
    for(unsigned n=0;n<3;n++) {
        b.check(b.pcm,b.pcm);
        assert(b.held==2+n*2);
    }
    b.check(0,0);
    b.check(0,0);
    // A held KEY_ON must not restart a terminated slot. An off/on pair
    // between adjacent sample boundaries does restart it.
    t.keys=0;
    b.edge();
    t.keys=1u<<31;
    b.check(b.pcm,b.pcm);
    assert(b.held==2);
    b.reset();
    b.voice(1,0x620,0x60,1,4);
    t.keys=2;
    for(unsigned i:{0,1,2,3,4,3,2,1,2,3,4}) {
        b.tick();
        assert(b.held==0x620+2*i);
    }
    b.reset();
    b.voice(2,0x450,0x40,2,5);
    t.keys=4;
    for(unsigned i:{0,1,5,4,3,2,4,3,2}) {
        b.tick();
        assert(b.held==0x450+2*i);
    }
    // Sweep all octave encodings and fractional endpoints. Independently
    // integrate pitch, reducing the integer part into a 60K-sample loop.
    for(unsigned oct=0;oct<16;oct++) for(unsigned fine:{0u,1u,523u,1023u}) {
        b.reset();
        b.voice(3,0x7ffcc,0x20,0,60000,oct*2048+fine);
        t.keys=8;
        t.monitor=3;
        uint64_t phase=0;
        for(unsigned n=0;n<321;n++) {
            b.tick();
            assert(b.held==((0x7ffcc+2*(phase>>18))&0x7ffff));
            phase+=(1024u+fine)<<(oct^8);
            phase%=uint64_t(60000)<<18;
            assert(t.position==phase>>30);
        }
    }
    b.reset();
    b.voice(0,0);
    t.keys=1;
    b.pcm=16384;
    auto &r=b.settings[0];
    r[5]=0xef00;
    b.check(0,16384);
    r[5]=0xff00;
    b.check(16384,0);
    r[5]=0xc000;
    b.check(8192,8192);
    r[5]=0xe200;
    b.check(8192,16384);
    r[5]=0;
    b.check(0,0);
    r[5]=0xe000;
    t.master=13;
    b.check(8192,8192);
    t.master=0;
    b.check(0,0);
    t.master=15;
    r[3]=0x00100000;
    b.check(8192,8192);
    r[3]=0;
    r[0]|=0x06000000;
    b.check(-16385,-16385);
    t.keys=0;
    int prev=32768;
    for(unsigned n=0;n<200;n++) {
        b.tick();
        int amp=-int16_t(t.left);
        assert(amp>=0 && amp<=prev);
        prev=amp;
    }
    assert(prev==0);
    // All slots and no stalls still fit within one 44.1 kHz interval.
    b.reset();
    b.jitter=false;
    for(unsigned i=0;i<32;i++) b.voice(i,i*1024);
    t.keys=0xffffffff;
    b.check(32767,32767);
    b.pcm=-16384;
    b.check(-32768,-32768);
    assert(b.reads==64);
    t.sample=1;
    b.edge();
    b.edge();
    assert(t.overrun);
    b.reset();
    std::puts("PASS: 32 PCM slots, phase and address wrapping, key transitions, loops, gain, pan, release and overflow");
}
