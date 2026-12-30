// SPDX-License-Identifier: GPL-3.0-or-later
#include "Vfes_saturn_pixels.h"
#include <cstdio>
#include <random>

int main() {
    Vfes_saturn_pixels video;
    std::mt19937 data(775);
    unsigned last = 0, middle = 0, flags = 6, expected = 0, expected_flags = 6;
    bool enabled = false;
    for (unsigned i = 0; i != 50000; ++i) {
        video.clk = 0;
        video.pixel = data() % 3 != 0;
        video.blend = data() & 1;
        video.rgb = data() & 0xffffff;
        video.hb = i % 36 < 7;
        video.vb = i % 227 < 24;
        video.hs = i % 36 < 2;
        video.vs = i % 227 < 8;
        video.field = (i / 227) & 1;
        video.eval();
        if (video.pixel) {
            expected_flags = flags;
            expected = middle;
            bool next_blank = video.hb || video.vb;
            if (enabled && !(flags & 6)) {
                unsigned next = next_blank ? middle : video.rgb;
                expected = 0;
                for (int shift = 0; shift < 24; shift += 8) {
                    auto channel = [shift](unsigned pixel) { return (pixel >> shift) & 255; };
                    unsigned average = (channel(last) + 2*channel(middle) + channel(next) + 2)/4;
                    expected |= average << shift;
                }
            }
            last = (flags & 6) ? video.rgb : middle;
            middle = video.rgb;
            enabled = video.blend;
            flags = video.hs*16 + video.vs*8 + video.hb*4 + video.vb*2 + video.field;
        }
        video.clk = 1;
        video.eval();
        if (video.control != expected_flags || video.colour != expected) {
            std::fprintf(stderr, "Pixel or timing mismatch on clock %u\n", i);
            return 1;
        }
    }
    std::puts("PASS: 50000 pixel pipeline clocks");
}
