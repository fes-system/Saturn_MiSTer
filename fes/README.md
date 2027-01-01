# Saturn on FES DE25

The DE25 project is [mister.saturn](ports/mister.saturn). The FES farm
selects that complete directory at the fork commit, as described in
[MiSTer ports](https://github.com/fes-system/fes/blob/main/docs/mister-ports.md).
Its files.qip, emu top, PLL specification and licence inventory belong together.
The original console and ST-V projects at the repository root are
unchanged. This target does not compile their RTL, use their memory
images or depend on their build files. The [GPL text](COPYING) applies
to the independently selected port. It does not declare a licence for
the original projects.

## What boots

Load a user-supplied 512 KiB Saturn BIOS as a BIN file in slot 2. A
16-bit transfer preserves file byte order in the DE25 memory window.
The first boot initializes volatile RAM and gives the master SH-2 its
reset vectors from that image. The SMPC starts with an unset clock,
region 1 and two digital pads. The clock counts from the cold start
date specified in ST-169. SETTIME sets the clock and SETSMEM stores
four bytes of settings. INTBACK reads a snapshot of both. A console
reset retains the running clock, settings and RAM. A new firmware
upload clears this state. The CD block reports an empty tray.
The left stick also drives the D-pad.
R2 and L2 supply C and Z respectively. A, B, X, Y, L, R and Start
use their names on the host. Pad readout follows the SMPC manual,
ST-169 tables 3.18 and 3.36, and the pad ID in ST-214.

The single NTSC clock is generated from CLK_50M. The shell receives
pixel enable, sync, active video and RGB for native capture and CPU HDMI.
The BIOS, RAM and video memory occupy the first 5.5625 MiB of the
shell's DDRAM grant. The cache fetches aligned 64-byte video strips
and 32-byte lines for the BIOS and both banks of work RAM. The two
tables are independent. Each fill holds its tag in a register, with the
line unavailable until the last word and its tag have both landed.
The eight-word fill starts at beat zero and the four-word fill starts
at beat four. Both finish at beat seven, so the reply path only needs
the beat count. The work RAM still indexes the four words from zero.
Stores invalidate the matching line, including
partial writes and SCU copies. Cell and bitmap reads have priority
over CPU traffic. The bitmap banks need the next row within one
line, so they precede the cell planes that start nine lines ahead.
An interrupted bitmap fetch drains one word before restarting.
A sample cache miss has priority over a new video
read. The delay buffer alternates with that combined port at command
boundaries. The backdrop has priority over all of them.
The renderer covers normal bitmap planes, back-screen colour and the
VDP1 operations used during firmware startup. NBG2 and NBG3 use
256-colour cells with one-word or two-word pattern names. Each layer
holds the current line and up to nine future rows in a 512-word RAM.
Each row starts 48 words after the previous row and can cross the
end of the RAM. Scroll and pattern settings are sampled when that
row begins fetching, so a change can take up to nine lines to appear.
A 16 KiB shared video cache
keeps repeated tile reads off the bus. The compositor selects one
of eight sprite priorities, supports the three colour RAM modes and
applies signed colour offsets after choosing the winning layer.

The drawing engine reads source pixels in colour bank, lookup table
and direct RGB modes. Scaled sprites support two vertices or any of
the nine zoom points. Gouraud interpolation uses the four corner
colours. Shadow, half luminance, half transparency and MSB operations
read the drawing page independently of the visible page. Both surfaces
store the first 352 columns of each row. Software reads of the VDP1
frame buffer do not see these rendered surfaces.

RBG0 uses rotation parameter A, unit scale and no coefficient table.
The supported map is one repeated 512×512 page of 8×8, 256-colour
cells with two-word names. VRAM B0 contains character data, B1 the
map. The renderer mirrors accepted B0 writes by byte lane. During
vertical blank it fetches the map and transform through the normal
video port. Active scanline reads have priority over new map words.
`boot_fetch` allows a PCM sample between any two video reads. All clients
hold their commands under waitrequest. If fetching misses the frame deadline the layer stays
transparent and the board test records the miss.

The CD block models a closed empty drive. The four command groups
start idle. Reading CR4 releases a reply for periodic drive status.
Neither the startup identifier nor an unread command result can be
overwritten by that update. Selector reset and the default 2048-byte
sector size complete without transferring data. The register protocol
follows ST-162 sections 3.2, 5.9, 7.1 and 7.8.

Disc transfers, the secondary SH-2, persistent storage and games are
outside this development target. The tests reject unclaimed bus
transactions, unsupported SCU operations and missed video deadlines.

The three SCU DMA levels handle software starts, direct copies and
descriptor lists. High work RAM, sound RAM and video memory use the
same byte enables and cache invalidations as processor accesses. A
host copy reserves the bus through its last write. A pending DSP D0
request waits for that write, so it sees the new contents even when
the processor starts both jobs back to back. An outstanding request
keeps its grant until the reply arrives.

The SCU DSP runs programs written through its host port. Four data
banks feed parallel register operations and the arithmetic unit. The
supported instructions include counted loops, delayed jumps, D0
transfers and termination with an optional interrupt. See
[ST-097](https://antime.kapsi.fi/sega/files/ST-097-R5-072694.pdf)
sections 2.3, 3.3 and 4. DMA triggered by video events and unrestricted
SCU programs are outside the tested subset.

The empty expansion socket decodes CS0 and CS1 reads, including the
cartridge ID byte. The bus returns high bits on the addressed lanes.
Writes and invalid lane combinations stay unclaimed. The firmware probes
CS0 again after leaving clock setup.

The sound CPU executes instructions that the guest loads into the
512 KiB sound RAM. Its 11.2896 MHz clock uses alternating enables
on the system clock. It shares the RAM with the SH-2 through a
round-robin arbiter. The bus holds a command through waitrequest and
routes the one outstanding reply to its requester. Stopping the sound
CPU drains the read and discards the reply. The SCSP stays active.
The 68000 adapter captures the RAM request on the same edge as the
bus transaction. Only RAM cycles change its address and direction.
SCSP register accesses leave the memory port idle.

The register interface follows [ST-077](https://antime.kapsi.fi/sega/files/ST-077-R2-052594.pdf#page=36).
Both CPUs can access slot registers and parameter storage. Three
prescalers use a 44.1 kHz enable. Interrupts reach the 68000 through
autovectors and the SH-2 through the SCU. EXTS exposes the two sampled
external inputs as read-only words. Both inputs are silent with an empty
drive.

For each 44.1 kHz mix the slot sequencer takes a coherent snapshot
of each voice's parameters. The 32 slots share a tagged PCM cache
with write invalidation. The mixer implements signed 8- and 16-bit
samples, fractional pitch, one-shot playback, forward, reverse and
alternating loops, modulation through the previous slot results,
envelope, level and stereo pan. A four-entry queue absorbs memory
latency and supplies signed stereo to the shell after three sample
periods. A missed deadline raises the error indicator.

Each slot can also send its output to one of sixteen effect inputs.
The SCSP effects processor consumes the previous sample's inputs in
parallel with the PCM sequencer. Its 128 steps use live coefficient,
address and program banks. The rotating scratch registers and delay
taps feed a signed multiply and add. Sixteen returns have independent
level and pan. The voices wait for the returns before master gain.
The delay buffer uses the normal 512 KiB sound RAM and supports packed
and linear samples. A write by any client snoops both audio caches.
The effect port alternates with the shared path at command boundaries,
so a missed delay tap never waits for both tile layers to read a complete
row. A pending transfer holds its owner through the last returned beat.
This processor is separate from the SCU DSP.

Program, coefficient, address, TEMP and MEMS registers have independent
CPU and DSP read ports. Each write enters a forwarding register before
it reaches the two RAM copies. Both readers take a matching value from
that register, so a physical read during a write to the same address
has no effect. Partial writes merge with the forwarded word. Reset
clears the pending write and the valid bits.

For the register layout and send levels see ST-077 chapter 4,
especially table 4.25. The [assembler manual](https://docs.exodusemulator.com/Archives/SSDDV25/segahtml/sndt/tool/dasm/hon/p04_10.htm)
describes the instruction operands. The [programming guide](https://docs.exodusemulator.com/Archives/SSDDV25/segahtml/sndt/tool/dasm/hon/p06_10.htm)
describes the delay buffer. The instruction bit positions were
cross-checked against the [MAME register decoder](https://github.com/mamedev/mame/blob/master/src/devices/sound/scspdsp.cpp).
The RTL is independent. The tests use synthetic parameter values.

Pitch uses the nearest sample and envelope rates are approximate.
The effect path targets startup. It does not reproduce exact sub-cycle
register collisions. Noise, LFO and CD audio are absent.

The eight bus responders decode the same registered SH-2 request in
parallel. The latch classifies the two external aliases and internal
window before the request reaches the devices. Probes still report the
original logical address. This keeps command decoding in the SMPC and the
drive out of the video and sound write enables. The Yosys check proves
that classification preserves every possible device address and keeps
all other addresses unclaimed. The proof considers every
address, direction, byte mask, data word and arbitrary decoder state. It
proves that at most one responder selects the request and finds an example
for each responder. The board test checks the live selects on every cycle.

## Standalone hardware tests

The two GPL test programs need no console firmware or game. Generate
them from the fork root with Python 3.11 or later. Each command writes
a new 512 KiB file. The checker interprets the SH-2 instructions and
checks the bus writes and controller response before a kit run.

```sh
python3 -I -B fes/tests/saturn_check.py display.bin
python3 -I -B fes/tests/verify_check.py display.bin
python3 -I -B fes/tests/saturn_check.py --channels channels.bin
python3 -I -B fes/tests/verify_check.py --channels channels.bin
```

With a signed-off package, launch one of these files in firmware slot 2.
Check the full 320 × 224 image for the corner marks, colour bars, 32
grey steps and alternating lines. Hold Right to light the right panel,
release, hold Left to light the left panel, then release again. With
neither button down both panels should be dark. The SH-2 reads the
SMPC port and changes the VDP2 palette. The host adds no overlay.

The display test is silent. Start with low speaker volume for the
channel test. It sends low-level noise to both channels when idle and
to just the selected side while a direction is held. The SH-2 sets up
one looping PCM voice and changes its pan register. This checks the
direct sound path. It does not exercise the effects processor, sound
CPU, disc hardware, slave processor or VDP1.

## Source and validation

The nine SH-2 modules under fes/sh2 in the project come from
[fes-system/MegaCD_MiSTer](https://github.com/fes-system/MegaCD_MiSTer/tree/d59b20d05de5e7b83ef631c4561aa859c8051b68/fes/sh2)
under GPL-3.0-or-later. The Saturn port adds RAM mapping hints on the small
register and cache arrays. It also signals the SCU when the SH7604 accepts
an external interrupt. The seven 68000 files under fes/m68k are unmodified
GPL-3.0-or-later sources from
[FES common RTL](https://github.com/fes-system/fes/tree/9f3faf4a90ea4e79d6f5c91c4f91394f26ac4892/sources/misteross/cores/fes-common/rtl/m68000).
The FES bus, peripherals, video units and shell
adapter use the same licence. Each source carries its own SPDX notice.
The private BIOS is a runtime input. The project embeds no ROM image.

The table accounts for the 68 entries without licence evidence in the
original single-SDRAM inventory. None is a source of this project. The
counts describe that inventory, not the number of replacement files.

| Original group | Inputs | DE25 implementation and limits |
| --- | ---: | --- |
| SH core, SH7604 and its memory | 17 | FES SH-2 execution, cache, DMA and on-chip peripherals. One processor runs. |
| Console, cartridge and memory controllers | 5 | `boot_board`, `boot_system`, `boot_control` and `boot_memory` use the shell DDRAM port. The cartridge socket reads empty. |
| SMPC, internal controller image and pad bridge | 8 | `boot_smpc` handles startup, INTBACK, SETTIME, SETSMEM and direct pad I/O without an SMPC firmware image. |
| VDP1, VDP2 and frame buffer | 6 | `boot_draw`, the VDP registers, raster and plane readers render the firmware display. Other drawing and rotation modes remain incomplete. |
| SH7034, CD block, CD firmware, SH memory and host CD bridge | 19 | `boot_cd` and `boot_tray` implement the empty drive protocol. There is no SH-1 firmware, sector path or disc playback. |
| SCU, DSP and local RAM | 5 | `boot_control`, `boot_irq`, `boot_dma` and `boot_dsp` handle interrupts, host transfers and the SCU processor subset above. |
| SCSP and 68000 control images | 4 | `boot_audio` uses the FES 68000. `boot_sound_port` and `boot_fetch` arbitrate RAM. `boot_sound`, `boot_voice`, `boot_fm`, `boot_sample_cache` and `boot_audio_queue` drive the direct sound path. `boot_effect` uses `boot_fx_store`, `boot_fx_codec` and `boot_fx_port` for effect processing. |
| ST-V EEPROM, gun, keyboard and mouse | 4 | Unused by this console BIOS project. |

This separation does not establish a licence for any of the original
inputs. Check the actual QIP and the independent project inventory on
every build, including changes to the clock sources.

From the fork root, set MISTEROSS to the absolute path of sources/misteross
in FES, OBJ to an owned build directory and BIOS to the firmware path.
The extended check runs until the guest paints a native frame.

```sh
port=fes/ports/mister.saturn
python3 "$MISTEROSS/scripts/mister_port.py" validate --tree "$port"
python3 "$MISTEROSS/scripts/port_licenses.py" check --tree "$port"
python3 "$MISTEROSS/boards/de25nano/mister_shell/build.py" check --port "$port"
bash "$port/fes/check_decode.sh"
bash "$port/fes/check_board_reset.sh"
bash "$port/fes/check_publish.sh"
bash "$port/fes/check_raster_port.sh"
bash "$port/fes/check_fm_delay.sh"
bash "$port/fes/check_cd_front.sh"
bash "$port/fes/check_dsp_front.sh" "$OBJ"
bash "$port/fes/check_queue.sh"
bash "$port/fes/check_fetch.sh"
bash "$port/fes/check_fx_codec.sh"
bash "$port/fes/check_fx_port.sh" "$OBJ"
bash "$port/fes/check_fx_ram.sh" "$OBJ"
bash "$port/fes/check_audio_bus.sh"
bash "$port/fes/check_sound_port.sh"
python3 "$MISTEROSS/scripts/verilator_jobs.py" run --stay --label saturn-local -- \
    bash "$port/fes/check_boot.sh" "$OBJ" "$BIOS" "$MISTEROSS" --continue
```

The board test drives the shell's WIDE file commands into emu and checks
the 320×224 native capture with DDR stalls and burst gaps. The full boot
test also presses Right, checks that the guest polls the pad during the
press and compares the frame before the press with the subsequent menu.
Set BOARD_OBJ to a separate private build directory with an OWNER file.
With a positive read latency, `--reset` exercises the status reset
while a read or a write is stalled, during a burst reply, and with a
pulse that ends before a read is accepted. It checks firmware retention
and compares the first 4096 stores after each restart against a cold
boot. The `--player` run includes these checks.

Use 0 for the upload and reset test alone, or a positive minimum read
latency in clocks for the full boot. SATURN_PRIVATE_FRAME optionally
names a local PPM file for inspecting the final frame. Add `--setup`
after a positive latency to confirm a language, leave the panel and
check both SETSMEM completion and the transition to the clock panel.
Use `--restart` to continue through a month change and Exit. This also
checks SETTIME, the retained month, the CS0 probe and the appearance of
the moving polygons and the multicolour startup graphic. After the
flash, the logo must show more than 900 colours with pixels from both
cell layers and the sprites on eight identical scans. The check
also requires register activity and a fresh sound CPU mailbox response
after restart. A halted CPU or an unclaimed access fails the run.

Use `--player` to continue until the empty-drive interface appears.
The check requires visible RBG0 and VDP1 pixels, pad polling and a
change and return of the control label after Right and Left. It also
requires DMA traffic, a completed SCU DSP program, distinct stereo
samples, no missed DAC slots and fewer than one in a thousand samples
at either rail. During the animated sequence it counts nonzero sends,
delay reads and writes, nonzero returns and active DAC output. It counts
both sample and delay grants under concurrent tile traffic. No single
sample or delay access may wait for a whole sample interval in the DDR model.
When SATURN_PRIVATE_FRAME is set, the startup image
goes to that path.
The three player samples append `.player.ppm`, `.right.ppm` and
`.left.ppm` to the same path. Keep all firmware images and captures
outside the source tree.

The cache proof observes the four inferred RAMs. It checks every write
address, beat, tag and byte through stalls, gaps and interrupted fills.
An arbitrary line tracks invalidation on a matching store or replacement.
Induction starts with a reset and checks that the controller and valid
bits are defined before use. RAM read contents are arbitrary. Eight
examples cover both banks, held commands, publication and reset.

The board proof checks the full cold sweep by induction. A reference
counter tracks the remaining stores and checks every address, data
pattern and mask under arbitrary backpressure. The same proof compares
the console reset against a run, drain and hold model. Eight traces
from the last clear word exercise stalled reads and writes, short
pulses, repeated warm starts and cold reset during a pending transfer.

The raster port check uses the bitmap reader and both configurations
of the tile reader. Each instance holds a stalled address across a
stop, drains an outstanding word once, and starts with empty line
buffers. It checks nine steps from reset and proves the control
invariants by induction. Eight witnesses per instance cover interrupted
transfers and resumed reads. These checks cover protocol behaviour.
The simulation separately tests pixel values and line deadlines.

The modulation test compares the four pending slots against a shift
queue. It checks ordering, host write priority, write inhibition and
the destination pointer by induction. The eight witnesses include a
stall, a simultaneous configuration change and a reset with queued
samples. Arithmetic and byte writes are exercised by the unit test.

The CD mailbox proof compares eight cycles after reset with a
four-state reference protocol. The divider is shortened to three
ticks in that test. There are six reachability checks including
staged commands and completions on a periodic boundary. The unit
simulation checks the full divider, including a coincident IRQ clear.

The DSP host port check uses Yosys, yosys-smtbmc and Z3. It checks
eight cycles of accesses while the DSP is stopped. A symbolic data
address tracks the most recent write. The proof checks readback,
port permissions, address increments and request completion. Six
reachability checks include a page wrap and stores at equal offsets
in different banks.

The stereo queue proof tracks independent counters for the requested,
launched, completed and presented samples. It checks ordered output
and underrun detection for fifteen cycles after reset. Every busy
cycle can finish a mix. Six witnesses cover buffer wrap, coincident
events, a missed deadline and reset after an underrun.
A separate induction proof checks each arbitrary stereo word against
an ordered list of three reservations. It allows arbitrary tick spacing
and mixer stalls. It checks correct order through the first deadline
miss, a sticky error until reset and fresh operation after reset.

The effect codec proof checks quantisation against a separate integer
model for every signed 24-bit input. It also checks exact read and
write round trips for linear and canonical packed memory words.

The 68000 bus proof replaces the CPU pins with unconstrained inputs.
It checks RAM selection, address stability through stalls and the
acknowledge and data seen by the CPU, including a stop mid-transfer.
The eight witnesses cover both devices and discarded replies.

The effect register proof tracks two arbitrary words by induction at
all five memory shapes. A separate seven-cycle test varies both read
addresses and the byte enables at each edge. Eighteen witnesses include
consecutive writes, two simultaneous readers, reset and split stores.

The delay RAM test tracks one arbitrary byte through ten cycles after
reset, updating its shadow only on accepted writes to that lane. It
checks the value on every matching effect read, including hits, and
checks stalled transfers and cancellation during warm restart. Six
reachability checks exercise hits, invalidation and refill, backpressure,
cancelled reads and simultaneous replies or writes on the other port.

The fetch proof models three independent clients with arbitrary addresses
and memory stalls. It checks request stability, reply ownership and PCM
priority at a command boundary. The eight witnesses include contention,
a deferred sample and a stalled write. The script first checks external
signals for thirteen cycles after reset. It then uses temporal induction
with assertions connecting the two arbiters to the pending transactions.
Completion time still depends on the memory returning data.

The sound RAM check uses bounded SAT over six cycles of bus traffic
after reset. It checks request stability, mutual exclusion, byte order,
write masks, grant order and the destination of every reply. Six
witnesses cover stalls, sound stores, each master's read completions
and consecutive grants under contention.
The simulation then exercises longer stalls and many successive grants.

```sh
python3 "$MISTEROSS/scripts/verilator_jobs.py" run --stay --jobs 2 --cap-minutes 220 --label saturn-board -- \
    bash "$port/fes/check_board.sh" "$BOARD_OBJ" "$BIOS" "$MISTEROSS" 19 --player
```

Local timing and kit trials use the FES Quartus job queue and DE25 kit
pool. A package needs board timing and signoff, then verification of
the loaded package and baseline restore on a DE25 kit.
