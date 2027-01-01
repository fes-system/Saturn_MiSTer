// SPDX-License-Identifier: GPL-3.0-or-later
// Private local run. Model waitrequest, a variable round trip and gaps in
// the read burst. Nothing in the model knows about Saturn addresses or I/O.
#include "Vtest_board.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

static void check(bool result, const char* message) {
    if (!result) throw std::runtime_error(message);
}

struct Bench {
    Vtest_board t;
    std::vector<uint64_t> ram = std::vector<uint64_t>(6*1024*1024/8,0xabad1deaabad1deaULL);
    unsigned clocks=0, latency, due=0, count=0, source=0, writes=0, reads=0;
    unsigned sound_registers=0, sound_messages=0;
    bool held=false, inhibit=false, accepted=false;
    uint32_t destination=0;
    uint8_t bytes=0;
    uint64_t value=0;
    uint32_t previous=0;
    uint64_t payload=0;
    uint8_t enables=0, length=0;
    bool store=false;
    explicit Bench(unsigned delay) : latency(delay) {}

    void edge() {
        t.clk=0;
        accepted=false;
        t.busy=inhibit || clocks%19==2 || clocks%19==3;
        t.returned=count && clocks>=due && clocks%13!=0;
        if (t.returned) t.read_data=ram[source++];
        t.eval();
        if (held) {
            check((t.read_word || t.write_word) && previous==t.location &&
                  store==t.write_word && length==t.burst, "command changed under waitrequest");
            if (store) check(payload==t.write_data && t.mask==enables,"store changed under waitrequest");
        }
        held=(t.read_word || t.write_word) && t.busy;
        if (held) {
            previous=t.location;
            payload=t.write_data;
            enables=t.mask;
            length=t.burst;
            store=t.write_word;
        }
        if (t.returned) --count;
        if ((t.read_word || t.write_word) && !t.busy) {
            unsigned index=t.location-0x6000000;
            check(!count && t.burst && index+t.burst<=ram.size(), "outstanding or invalid DDR access");
            check(t.read_word!=t.write_word,"read/write collision");
            if (t.read_word) {
                check(t.initialized,"execution before cold clear");
                ++reads;
                source=index;
                count=t.burst;
                due=clocks+latency+clocks%6;
            } else {
                check(t.burst==1 && t.mask,"empty or burst store");
                accepted=true;
                destination=index;
                bytes=t.mask;
                value=0;
                ++writes;
                for (unsigned i=0;i<8;i++) if (t.mask & (1u<<i)) {
                    const uint64_t m=uint64_t(255)<<(8*i);
                    value|=t.write_data&m;
                    ram[index]=(ram[index]&~m)|(t.write_data&m);
                }
            }
        }
        check(!t.decode_collision,"multiple responders for one SH-2 access");
        if (t.sound_error) {
            std::fprintf(stderr,"sound bus address %06x\n", t.sound_address);
            throw std::runtime_error("sound CPU halted or sent an unclaimed request");
        }
        if (t.sound_stopped) sound_registers=sound_messages=0;
        if (t.sound_register) ++sound_registers;
        if (t.sound_mailbox) ++sound_messages;
        if (t.unclaimed) {
            std::fprintf(stderr,"unclaimed %08x at %08x\n", t.address,t.pc);
            throw std::runtime_error("unclaimed bus request");
        }
        t.clk=1;
        t.eval();
        ++clocks;
    }

    void advance(unsigned n) {
        while (n--) edge();
    }

    void word(uint16_t value) {
        unsigned timeout=1000;
        while (t.wait_file && timeout) { --timeout; edge(); }
        check(timeout,"file transfer stalled");
        t.host_data=value;
        t.strobe=1;
        edge();
        t.strobe=0;
        advance(3);
    }

    void command(uint16_t code, uint16_t data, bool file=true) {
        t.file_select=file;
        t.user_select=!file;
        word(code);
        word(data);
        // The FES shell sends all eight 16-bit status words.
        if (!file && code==0x1e) for (int i=1;i<8;i++) word(0);
        t.file_select=0;
        t.user_select=0;
        advance(4);
    }

    void stick(unsigned port, uint16_t xy) {
        t.user_select=1;
        word(0x1a);
        word(port);
        word(xy);
        t.user_select=0;
        advance(4);
    }

    void upload(unsigned slot, const std::vector<uint8_t>& image, size_t size) {
        command(0x55,slot);
        t.file_select=1;
        word(0x56);
        word(0x2e42); // .B
        word(0x494e); // IN
        t.file_select=0;
        advance(4);
        command(0x53,0xff);
        // The runtime's one-MiB command fits an entire firmware image.
        t.file_select=1;
        word(0x54);
        for (size_t off=0;off<size;off+=2)
            word(image[off]|(image[off+1]<<8));
        t.file_select=0;
        advance(4);
        command(0x53,0);
    }
};

static void initialize(Bench& b, const std::vector<uint8_t>& image) {
    auto& t=b.t;
    t.reset=1;
    t.test_lock=0;
    b.edge();
    check(!t.test_ready,"reported ready with no clock lock");
    t.test_lock=1;
    b.edge();
    check(!t.test_ready,"released on the first clock");
    b.edge();
    check(t.test_ready,"lock failed to propagate");
    t.test_lock=0;
    t.eval();
    check(!t.test_ready,"lost PLL lock without clearing ready");
    t.test_lock=1;
    b.advance(12);
    check(t.wide,"file port is not wide");
    b.command(0x1e,1,false);
    t.reset=0;
    b.advance(12);
    b.upload(3,image,16);
    check(!b.writes && !t.loaded,"accepted the wrong slot");
    b.upload(2,image,16);
    check(!t.loaded && t.invalid_image,"accepted a short file");
    b.command(0x1e,0,false);
    b.command(2,0,false);
    b.command(3,0,false);
    b.stick(0,0xc040);
    check(t.pad==9,"left stick up-right");
    b.stick(1,0x40c0);
    check(t.pad==9,"controller ports crossed");
    b.stick(0,0x3fc1);
    check(!t.pad,"stick neutral zone");
    b.stick(0,0);
    b.stick(1,0);
    b.upload(2,image,image.size());
    b.advance(8);
    check(t.loaded && !t.invalid_image,"valid BIOS was rejected");
    for (unsigned i=0;i<image.size();i++)
        check(((b.ram[i/8]>>(8*(i%8)))&255)==image[i],"firmware upload byte order");
    for (unsigned i=0;!t.initialized && i<1500000;++i) b.edge();
    check(t.initialized,"cold clear stalled");
    for (unsigned i=0x10000;i<0xb2000;i++)
        check(b.ram[i]==(i<0xb0000?0:~uint64_t(0)),"incorrect RAM initialization");
}

// Compare the accepted store stream with an independent cold boot. A
// read-count check would depend on which instruction lines survived.
enum class Interruption { Cold, Read, Write, Return, Pulse };
using Stores = std::vector<uint64_t>;

static Stores reboot(const std::vector<uint8_t>& image, unsigned latency, Interruption when) {
    Bench b(latency);
    auto& t=b.t;
    initialize(b,image);
    if (when!=Interruption::Cold) {
        const bool returning=when==Interruption::Return;
        const bool writing=when==Interruption::Write;
        const bool pulse=when==Interruption::Pulse;
        bool found=false;
        for (unsigned i=0;i<2000000 && !found;++i) {
            b.inhibit=!returning && (writing ? t.write_word : t.read_word);
            b.edge();
            found=returning ? b.count!=0 : b.held && b.inhibit && b.store==writing;
        }
        check(found && !t.warm,"no transaction to reset");
        if (returning) b.due=b.clocks+145;
        unsigned nr=b.reads,nw=b.writes;
        b.command(0x1e,1,false);
        check(t.warm && t.loaded && t.initialized,"status reset dropped the image");
        b.advance(12);
        if (pulse) b.command(0x1e,0,false);
        check(b.reads==nr && b.writes==nw && (returning ? b.count!=0 : b.held),
              "transfer lost during reset");
        b.inhibit=false;
        // A short pulse can end before the bridge accepts the request.
        if (pulse) {
            while (b.held) b.edge();
            check(!t.warm && t.restarting && b.reads==nr+1 && b.writes==nw,
                  "reset pulse lost at acceptance");
        } else {
            b.advance(200+latency);
            check(t.restarting && !b.held && !b.count && b.reads==nr+(!returning && !writing) &&
                  b.writes==nw+writing,"old transfer duplicated or not drained");
            b.command(0x1e,0,false);
        }
    }
    check(!t.warm && t.loaded && t.initialized && !t.invalid_image,"reset release dropped BIOS");
    Stores log;
    for (unsigned i=0;i<2000000 && log.size()<8192;++i) {
        b.edge();
        if (b.accepted) {
            log.push_back((uint64_t(b.destination)<<8)|b.bytes);
            log.push_back(b.value);
        }
    }
    check(log.size()==8192 && !t.restarting && !t.audio_overrun && !t.missed,
          "no forward progress after reset");
    for (unsigned i=0;i<image.size();i++)
        check(((b.ram[i/8]>>(8*(i%8)))&255)==image[i],"firmware retention");
    return log;
}

static void test_reset(const std::vector<uint8_t>& image, unsigned latency) {
    const auto cold=reboot(image,latency,Interruption::Cold);
    for (auto when : {Interruption::Read, Interruption::Write, Interruption::Return, Interruption::Pulse})
        check(reboot(image,latency,when)==cold,"warm stores differ from cold boot");
    std::puts("PASS: status reset during held read, held write, outstanding burst and short pulse");
}

int main(int argc, char** argv) try {
    const bool player=argc==4 && std::string(argv[3])=="--player";
    const bool restart=player || (argc==4 && std::string(argv[3])=="--restart");
    const bool setup=restart || (argc==4 && std::string(argv[3])=="--setup");
    const bool reset=argc==4 && std::string(argv[3])=="--reset";
    if (argc!=3 && !setup && !reset) return 2;
    std::ifstream input(argv[1],std::ios::binary);
    std::vector<uint8_t> image(512*1024);
    check(input.read(reinterpret_cast<char*>(image.data()),image.size()) && input.peek()==EOF,
          "expected a 512 KiB local BIOS");
    Bench b(std::stoul(argv[2]));
    if (setup && !b.latency) return 2;
    if (reset) {
        if (!b.latency) return 2;
        test_reset(image,b.latency);
        return 0;
    }
    auto& t=b.t;
    initialize(b,image);
    std::puts("PASS: shell WIDE file slot, image validation and cold RAM clear");
    if (!b.latency) return 0;
    unsigned beats=0, painted=0, frames=0, visible=0;
    unsigned history=0, video=0, prior_reads=0, misses=0;
    unsigned foreground=0, background=0, sprites=0, rotation=0;
    unsigned complete=0;
    std::vector<uint16_t> dots(320*224), before;
    auto capture=[&](const std::string& suffix) {
        const char* path=std::getenv("SATURN_PRIVATE_FRAME");
        if (!path) return;
        std::ofstream out(std::string(path)+suffix,std::ios::binary);
        out << "P6\n320 224\n255\n";
        for (uint16_t p:dots) {
            out.put((p>>11)*255/31);
            out.put(((p>>5)&63)*255/63);
            out.put((p&31)*255/31);
        }
        out.close();
        check(out.good(),"could not save the requested private frame");
    };
    bool button_seen=false, pressing=false, saved=false, moved=false;
    auto differences=[&]() {
        unsigned changed=0;
        for (size_t i=0;i<dots.size();++i) if (dots[i]!=before.at(i)) ++changed;
        return changed;
    };
    bool clock_panel=false, set_time=false, read_slot=false;
    bool startup=false, blanked=false, pressed_right=false, pressed_left=false;
    unsigned samples=0, active=0, stereo=0, railed=0, transfers=0, programs=0;
    unsigned sends=0, returns=0, taps=0, stores=0, opening_audio=0;
    unsigned effect_age=0, longest_wait=0, interleaved=0;
    unsigned sample_age=0, sample_peak=0, shared_samples=0;
    unsigned stable=0;
    std::vector<uint16_t> play, next, particles, settled;
    unsigned intro_frames=0, motion=0;
    // The empty-drive panel is drawn while the firmware is still in
    // its startup sequence. Allow it to settle before the first press.
    constexpr unsigned select_next=480, select_previous=select_next+120;
    constexpr unsigned hold=11;
    for (unsigned cycle=0;cycle<(player ? 2800000000u : restart ? 1100000000u : 700000000u);++cycle) {
        b.edge();
        check(!t.audio_overrun,"missed DAC slot");
        effect_age=t.effect_wait ? effect_age+1 : 0;
        if (effect_age>longest_wait) longest_wait=effect_age;
        interleaved+=t.effect_grant_with_tiles;
        sample_age=t.sample_wait ? sample_age+1 : 0;
        if (sample_age>sample_peak) sample_peak=sample_age;
        shared_samples+=t.sample_grant_with_tiles;
        check(!t.dma_fault,"unsupported SCU transfer or processor operation");
        programs+=t.dsp_complete;
        transfers+=t.dma_word;
        if (set_time && !startup && t.display_on && (t.enabled&0x1f)==15) {
            sends+=t.effect_send;
            taps+=t.effect_read;
            stores+=t.effect_write;
            if (t.sample_tick) {
                returns+=t.effect_output;
                opening_audio+=t.pcm_left || t.pcm_right;
            }
        }
        if (t.sample_tick) {
            ++samples;
            active+=t.pcm_left || t.pcm_right;
            stereo+=t.pcm_left!=t.pcm_right;
            auto rail=[](unsigned w) { return w==0x7fff || w==0x8000; };
            railed+=rail(t.pcm_left) || rail(t.pcm_right);
        }
        if (player) {
            check(!t.draw_fault,"drawing command failed");
            check(!t.drive_blocked,"unsupported drive operation");
            if (t.polled_pad && t.pad==1 && startup) pressed_right=true;
            if (t.polled_pad && t.pad==2 && startup) pressed_left=true;
        }
        if (pressing && t.polled_pad) button_seen=true;
        if (visible>=170 && t.settings_saved) saved=true;
        if (visible>=470 && t.time_saved) set_time=true;
        if (set_time && t.socket_read) read_slot=true;
        if (t.pixel && t.display_on && t.x<320 && t.y<224) {
            foreground+=t.layer==2;
            background+=t.layer==3;
            sprites+=t.layer==6;
            rotation+=t.layer==4;
        }
        if (t.late!=history) {
            history=t.late;
            std::fprintf(stderr,"late %x at %u,%u, BGON=%04x, bitmap %d beat %u; cells %d column %u\n",
                         history,t.x,t.y,t.enabled,t.bitmap_active,t.bitmap_beat,t.cells_active,t.column);
        }
        if (t.read_word && !t.busy && t.burst>1) ++video;
        if (t.pixel && t.x==0) {
            if (t.display_on && (t.bitmap_active || t.cells_active) && misses++<12)
                std::fprintf(stderr,"line %d video reads %u / %u; bitmap %d beat %u; cells %d column %u\n",
                             t.y,video,b.reads-prior_reads,t.bitmap_active,t.bitmap_beat,t.cells_active,t.column);
            video=0;
            prior_reads=b.reads;
        }
        if (t.line_we) {
            check(beats<40*224 && t.line_y==beats/40 && t.line_beat==beats%40,"capture gap");
            for (unsigned i=0;i<8;i++)
                dots[8*beats+i]=t.line_data[i/2]>>((i&1)*16);
            ++beats;
            if (t.line_data[0] || t.line_data[1] || t.line_data[2] || t.line_data[3]) ++painted;
        }
        if (!t.frame_done) continue;
        ++frames;
        check(t.frame_width==320 && t.frame_height==224 && beats==40*224,"incomplete frame");
        if (painted) ++visible;
        if (frames%100==0 || (painted && visible==1) || t.missed)
            std::fprintf(stderr,"frame %u visible %u painted %u missed %u reads %u writes %u pc %08x\n",
                         frames,visible,painted,t.missed,b.reads,b.writes,t.pc);
        if (visible>=3) check(!t.missed,"video fetch missed its line");
        if (painted && (visible==110 || visible==119)) {
            pressing=visible==110;
            if (pressing) before=dots;
            b.command(2,pressing,false);
            check(t.pad==pressing,"joystick command did not reach the digital pad");
        }
        if (!moved && visible>=140 && painted>8000) {
            check(button_seen,"guest did not poll a pressed pad");
            unsigned changed=differences();
            check(changed>=128,"menu did not visibly respond to the joystick");
            std::fprintf(stderr,"menu response: %u changed pixels\n",changed);
            moved=true;
        }
        if (setup && painted) {
            // Confirm the language, then leave that panel with A. Check the
            // SMPC transaction separately from the visible screen change.
            if (visible==170 || visible==260) {
                check(moved,"language selection incomplete");
                before=dots;
                b.command(2,1u<<4,false);
            }
            if (visible==181 || visible==271) b.command(2,0,false);
            if (visible==230) check(differences()>512,"language was not accepted");
        }
        if (setup && !clock_panel && visible>=360 && painted>8000) {
            check(saved,"SETSMEM did not complete");
            check(differences()>4096,"setup did not advance to the clock panel");
            clock_panel=true;
            std::puts("PASS: language confirmation, SMPC settings and transition to clock setup");
        }
        if (restart && painted) {
            if (visible==380) {
                check(clock_panel,"clock setup incomplete");
                before=dots;
                b.command(2,8,false);
            }
            if (visible==420) b.command(2,2,false);
            if (visible==470) b.command(2,16,false);
            if (visible==391 || visible==431 || visible==481) b.command(2,0,false);
        }
        // The opening starts on black. Compare sparse moving polygons
        // with a later, more populated frame before the logo flash.
        if (set_time && !startup && t.display_on && (t.enabled&0x1f)==15 &&
            painted>=32 && painted<8000) {
            ++intro_frames;
            if (particles.empty()) particles=dots;
            if (painted>2500 && motion<4096) {
                motion=0;
                for (size_t j=0;j<dots.size();++j) motion+=dots[j]!=particles[j];
            }
        }
        // A sprite on an otherwise empty frame used to satisfy the colour
        // count alone. Require both cell layers to contribute to the output.
        const bool logo=read_slot && t.display_on && (t.enabled&0x0c)==0x0c &&
                        foreground>384 && background>16384 && sprites>2000 && painted>8000;
        // The first complete layers can still be in the white flash.
        // Wait for the fade to stop changing the scanout.
        if (!logo || startup) complete=0;
        else if (!complete || settled!=dots) {
            settled=dots;
            complete=1;
        } else ++complete;
        if (!startup && moved && (restart ? complete==8 : (painted>8000 && (!setup || clock_panel)))) {
            std::set<uint16_t> colours(dots.begin(),dots.end());
            if (restart && colours.size()<=900) {
                // A long wait in the bright part of the transition is
                // possible when external RAM is slow. Wait for a change.
                foreground=background=sprites=rotation=0;
                beats=painted=0;
                continue;
            }
            check(colours.size()>8,"expected a multicolour firmware screen");
            if (restart) {
                check(b.sound_registers && b.sound_messages,"no sound CPU response since SNDON");
                std::puts("PASS: sound CPU register activity and mailbox response after restart");
                check(t.month==2,"SETTIME did not preserve the changed month");
                check(intro_frames>10 && motion>=4096,"opening motion missing");
                std::fprintf(stderr,"opening motion: %u frames and %u changed dots\n",intro_frames,motion);
                check(differences()>4096 && colours.size()>900,"incomplete startup graphic");
                std::fprintf(stderr,"NBG2 %u NBG3 %u sprite %u selected pixels\n",foreground,background,sprites);
                std::puts("PASS: SETTIME, empty cartridge probe and colour startup graphic");
            }
            capture("");
            std::fprintf(stderr,"frame %u: %zu distinct RGB565 colours, %u nonzero beats\n",
                         frames,colours.size(),painted);
            std::puts("PASS: BIOS boot through emu, hps_io and native 320x224 capture");
            if (!player) return 0;
            startup=true;
        }
        if (startup && !painted) blanked=true;
        if (blanked && (t.enabled&0x11)==0x11 && sprites>12000 && rotation>6000) {
            // The controls appear long before the fade-in finishes. Wait for
            // the white caption panel before starting the input sequence.
            unsigned lit=0;
            for(unsigned y=198;y<220;y++) for(unsigned x=96;x<224;x++) {
                uint16_t p=dots[y*320+x];
                lit+=((p>>11)>=27 && ((p>>5)&63)>=55 && (p&31)>=27);
            }
            if (!stable && lit<700) {
                foreground=background=sprites=rotation=0;
                beats=painted=0;
                continue;
            }
            // A stable foreground, a moving rotation layer, and two pad
            // transactions. Compare the control label separately so the
            // moving backdrop cannot by itself pass the input check.
            if (++stable==1) {
                std::fprintf(stderr,"player at %u: RBG0 %u sprite %u selected pixels\n",frames,rotation,sprites);
                before=dots;
            }
            if (stable==select_next) {
                check(differences()>512,"stationary player screen");
                play=dots;
                capture(".player.ppm");
                pressed_right=false;
                b.command(2,1,false);
                check(t.pad==1,"player Right did not reach the pad");
            }
            if (stable==select_next+hold || stable==select_previous+hold) {
                b.command(2,0,false);
                check(t.pad==0,"player pad not released");
            }
            if (stable==select_previous) {
                check(pressed_right,"player did not poll Right");
                next=dots;
                capture(".right.ppm");
                pressed_left=false;
                b.command(2,2,false);
                check(t.pad==2,"player Left did not reach the pad");
            }
            if (stable==select_previous+120) {
                check(pressed_left,"player did not poll Left");
                capture(".left.ppm");
                unsigned switched=0, restored=0;
                for(unsigned y=198;y<220;y++) for(unsigned x=96;x<224;x++) {
                    unsigned i=y*320+x;
                    // Glyphs are dark on a pale panel. Ignore small gradient
                    // changes, including those from the moving star field.
                    auto ink=[](uint16_t p){return ((p>>5)&63)<24;};
                    if (ink(play[i])!=ink(next[i])) {
                        switched++;
                        restored+=ink(dots[i])==ink(play[i]);
                    }
                }
                std::fprintf(stderr,"player label: %u changed dots and %u restored\n",switched,restored);
                check(switched>160 && restored*10>switched*9,"player control selection did not return");
                std::fprintf(stderr,"DAC: %u ticks %u active %u stereo %u rails, SCU: %u transfers %u programs\n",
                             samples,active,stereo,railed,transfers,programs);
                check(programs && transfers>=16384,"no completed DSP program or insufficient DMA traffic");
                check(samples>44100 && active>4096 && stereo>512,"missing stereo synthesis");
                check(railed*1000u<samples,"sustained clipping");
                std::puts("PASS: SCU transfers and DSP completion, real-time stereo DAC service");
                std::fprintf(stderr,"Effects: %u sends %u taps %u stores %u returns %u audible ticks\n",
                             sends,taps,stores,returns,opening_audio);
                check(sends>1024 && taps>4096 && stores>1024,"missing effect input or delay memory");
                check(returns>1024 && opening_audio>1024,"missing effect output during opening");
                std::fprintf(stderr,"Delay port: %u interleaved grants, longest wait %u clocks\n",
                             interleaved,longest_wait);
                check(interleaved!=0,"no effect grants during tile traffic");
                check(longest_wait<608,"a single delay access occupied an entire sample interval");
                std::fprintf(stderr,"Sample port: %u interleaved grants, longest wait %u clocks\n",
                             shared_samples,sample_peak);
                check(shared_samples!=0,"no sample grants during tile traffic");
                check(sample_peak<608,"a single sample read occupied an entire sample interval");
                std::puts("PASS: effects during the animated opening");
                std::puts("PASS: empty player, animated RBG0, VDP1 controls and two-way pad response");
                return 0;
            }
        }
        foreground=background=sprites=rotation=0;
        beats=painted=0;
    }
    if (startup) throw std::runtime_error("player did not finish fading or responding to controls");
    throw std::runtime_error("did not produce the firmware menu");
} catch (const std::exception& e) {
    std::fprintf(stderr,"FAIL: %s\n",e.what());
    return 1;
}
