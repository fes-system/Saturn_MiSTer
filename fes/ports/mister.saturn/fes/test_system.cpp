// SPDX-License-Identifier: GPL-3.0-or-later
#include <algorithm>
#include <string>
// Private firmware diagnostic. All peripheral responses come from the RTL.
#include "Vfes_saturn_console.h"
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <vector>

static void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

int main(int argc, char **argv) {
    if (argc != 2 && argc != 3) return 2;
    const bool extend=argc==3 && std::string(argv[2])=="--continue";
    if (argc==3 && !extend) return 2;
    unsigned active=0, coloured=0;
#ifdef FES_NATIVE_CAPTURE
    unsigned reported=0, beats=0, nonzero_beats=0;
#endif
    std::ifstream input(argv[1], std::ios::binary);
    std::vector<uint8_t> image(512*1024);
    if (!input.read(reinterpret_cast<char*>(image.data()),image.size()) || input.peek()!=EOF) return 3;
    Vfes_saturn_console sys;
    std::vector<uint64_t> memory(6*1024*1024/8);
    // Volatile fresh, unformatted backup RAM. Preserve across guest resets.
    std::fill_n(memory.begin()+0xb0000,0x2000,~uint64_t(0));
    uint64_t cycle=0;
    unsigned wait=0, issued=0, work_fetches=0, system_status=0;
    bool saw_info=false, wrote_patterns=false;
    bool sound_off=false, sound_control=false, sound_ram=false;
    uint64_t response=0;
    sys.nmi_pin=1;
    sys.rtc_valid=0;
    sys.pad1=sys.pad2=0;
    sys.rtc_bcd=0x19935c31235959ULL;
    sys.region=1;
    sys.dot_select=0;
    sys.cd_tick=1;
    auto edge=[&] {
        sys.clk=0;
        sys.tick=1;
        sys.smpc_tick=(cycle%28)==0;
        sys.ram_wait=cycle%19==2 || cycle%19==3;
        sys.ram_return=wait==1;
        sys.ram_rdata=response;
        sys.eval();
        if (wait) --wait;
        if (sys.ram_read || sys.ram_write) {
            check((sys.ram_address>>21)==0x30,"outside the shell grant");
            unsigned index=sys.ram_address&0x1fffff;
            check(index<memory.size() && !(sys.ram_read && sys.ram_write),"bad memory request");
            if (!sys.ram_wait) {
                if (sys.ram_read) {
                    check(!sys.ram_return && !wait, "multiple outstanding CPU reads");
                    response=memory[index];
                    wait=2+cycle%4;
                } else {
                    if (sound_control && index==0xa0000 && sys.ram_mask) sound_ram=true;
                    if (index==0x60000 && sys.ram_mask) wrote_patterns=true;
                    for (int i=0;i<8;i++) if (sys.ram_mask & (1u<<i)) {
                        auto m=uint64_t(255)<<(8*i);
                        memory[index]=(memory[index]&~m)|(sys.ram_wdata&m);
                    }
                }
            }
        }
        sys.clk=1;
        sys.eval();
        cycle++;
    };
    sys.reset=1;
    sys.cpu_reset=1;
    sys.download=0;
    sys.upload_write=0;
    for(int i=0;i<8;i++) edge();
    sys.reset=0;
    sys.download=1;
    for(unsigned a=0;a<image.size();a+=2) {
        while(sys.upload_wait) edge();
        sys.upload_write=1;
        sys.upload_address=a;
        sys.upload_data=image[a]|(image[a+1]<<8);
        edge();
        sys.upload_write=0;
    }
    sys.download=0;
    for(int i=0;i<12;i++) edge();
    check(sys.loaded && !sys.invalid_image,"firmware transfer rejected");
    for(unsigned i=0;i<image.size();++i)
        check(((memory[i/8] >> (8*(i%8)))&255)==image[i],"upload byte order");
    sys.cpu_reset=0;
    for(unsigned i=0;i<480000000;i++) {
        sys.eval();
        if(sys.status_irq) ++system_status;
        if (i%25000000==0) std::fprintf(stderr,"Progress: %u instructions PC=%08x addr=%08x wr=%d io=%d status=%u\n",
                                         issued,sys.pc,sys.addr,sys.wr,sys.io_valid,system_status);
        if (sys.de) {
            ++active;
            if (sys.rgb) ++coloured;
        }
        if (extend && i%25000000==0) std::fprintf(stderr,"active=%u nonblack=%u missed=%d\n",active,coloured,sys.missed);
#ifdef FES_NATIVE_CAPTURE
        if (extend && sys.line_we) {
            unsigned width=(sys.frame_width+7)/8;
            check(width && sys.line_y==beats/width && sys.line_beat==beats%width,
                  "nonsequential capture");
            ++beats;
            if (sys.line_data[0] || sys.line_data[1] || sys.line_data[2] || sys.line_data[3])
                ++nonzero_beats;
        }
        if (extend && sys.captured_frames!=reported) {
            reported=sys.captured_frames;
            if (reported==1 || reported%100==0 || sys.visible_frames)
                std::fprintf(stderr,"DE25 capture: frames=%u visible=%u size=%ux%u\n",
                             reported,sys.visible_frames,unsigned(sys.frame_width),unsigned(sys.frame_height));
            check(beats==((sys.frame_width+7u)/8)*sys.frame_height,"short capture frame");
            if (sys.visible_frames) {
                check(!sys.missed && nonzero_beats && coloured && sys.frame_width && sys.frame_height,
                      "incomplete video transfer");
                std::puts("PASS: non-black guest data in the DE25 capture stream");
                return 0;
            }
            beats=0;
            nonzero_beats=0;
        }
#endif
        if(sys.execute) {
            unsigned off=sys.pc & 0x1fffffff;
            if ((off>>20)==0x60 || (off>>20)==2) {
                off=(off>>20)==2 ? 0x100000+(off&0xfffff) : 0x200000+(off&0xfffff);
                ++work_fetches;
            } else check(off<image.size(),"invalid instruction target");
            check((off&1)==0, "odd instruction");
            auto data=memory[off/8]>>(8*(off%8));
            check(((data&255)*256+((data>>8)&255))==sys.insn,"instruction differs from memory");
            ++issued;
        }
        if (sys.cd_request && sys.cd_complete) {
            if ((sys.cd_parameters >> 56)==1) saw_info=true;
            std::printf("CD request %02x dispatched at %u\n",unsigned(sys.cd_parameters>>56),issued);
        }
        if (sys.cd_request && !sys.cd_complete) {
            std::printf("CD command %02x executed=%u RAM execution=%u status=%u\n",
                         unsigned(sys.cd_parameters>>56),issued,work_fetches,system_status);
            return 1;
        }
        // Require command acceptance, a subsequent SCSP write and further
        // instruction retirement. Never count an unclaimed bus cycle.
        if (sys.wr && !sys.io_valid && sys.addr==0x2010001f &&
            sys.lanes==1 && (sys.wdata&255)==7) sound_off=true;
        if (sound_off && sys.wr && sys.sound && sys.addr==0x25b00400 &&
            sys.lanes==8 && sys.audio_reset) sound_control=true;
        if (!extend && sound_ram && sys.execute && saw_info && wrote_patterns &&
            work_fetches && system_status==2) {
            std::puts("PASS: master continued past sound-off, SCSP configuration and sound RAM write");
            return 0;
        }
        if (sys.io_valid) {
            std::fprintf(stderr,"Unclaimed %s %08x lanes=%x after %u instructions\n",
                         sys.wr ? "write" : "read",sys.addr,sys.lanes,issued);
            return 1;
        }
        edge();
    }
    std::fprintf(stderr,"Timeout after %u instructions\n",issued);
    return 7;
}
