// SPDX-License-Identifier: GPL-3.0-or-later
#include <cstdint>
#include "Vfes_saturn_empty_tray.h"
#include <cassert>
#include <cstdio>

int main() {
    Vfes_saturn_empty_tray drive;
    for (unsigned command=0;command<256;++command) {
        drive.parameters=uint64_t(command)<<56;
        drive.request=0;
        drive.eval();
        assert(drive.report == 0x07ffffffffffffffULL);
        assert(!drive.complete && !drive.events);
        drive.request=1;
        drive.eval();
        assert(drive.complete==(command==0 || command==1 || command==6 ||
                                command==0x48 || command==0x60 || command==0x67 || command==0x75));
        if (command==0x67) assert(drive.result==0x0700000000000000ULL);
        assert(drive.events==(command==0x75 ? 0x0200 :
                              (command==0x48 || command==0x60) ? 0x40 : 0));
        if (command==6) assert((drive.result>>32)==0x07ffffff);
        if (drive.complete) assert((drive.result>>56)==7);
    }
    for(unsigned flags=0;flags<256;flags++) for(unsigned part=0;part<256;part++) {
        drive.parameters=0x4800000000000000ULL | uint64_t(flags)<<48 | uint64_t(part)<<24;
        drive.eval();
        bool allowed=flags ? (flags%4==0) : part<24;
        assert(bool(drive.complete)==allowed && drive.events==(allowed?0x40:0));
        assert(drive.result==drive.report);
    }
    for(unsigned sizes=0;sizes<65536;sizes++) {
        drive.parameters=0x6000000000000000ULL | uint64_t(sizes)<<40;
        drive.eval();
        assert(bool(drive.complete)==(sizes==0) && drive.events==(sizes?0:0x40));
    }
    puts("PASS: empty drive, selector reset, sector size and unsupported command backpressure");
}
