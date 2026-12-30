# FES port

This fork targets Saturn for the FES DE25 against the FES MiSTer shell
(fes-system/fes ADR 0011). Upstream: https://github.com/MiSTer-devel/Saturn_MiSTer. The `master` branch mirrors
upstream; port work is on `fes`. Port files live under `fes/`; every edit to
an upstream file is marked `FES:` with its reason.

## Changes from upstream

The DE25 target is the Saturn project at upstream 964714a0655ca10321c735da2dfb7d828d9966e0.
The two dual-module projects list sdram2 directly so the Saturn shell sees one
forwarded clock. The primary controller keeps its reset counter and edge
detector at module scope so they retain state across clocks in Quartus Pro.
files.qip lists the five memory images for provenance review.

## Bring-up

1. The four retune profiles follow the PAL and dot-select settings in
   Saturn.sv. Register initializers moved to module scope for Quartus Pro.
   The shell generates the clocks. The DE25 fit times the FX68K paths at
   full rate and keeps the core paths timed across the replaced MiSTer
   host and scaler. Review the resulting timing reports before kit use.
   The shell DQ cells sample at 9/11, 16/20, 20/26 or 17/20 of a
   controller cycle, depending on the active clock. The controller takes
   the registered word at READ + 5.0 and buffers the pair with the delayed
   state[6] tag. This adds one RAM cycle to the original output schedule.
   Confirm VDP2 fetch deadlines and SCSP read data on the hardware.
2. Check both memory interfaces. The single-module path routes RAMH loads
   and stores to rtl/ddram.sv at byte base 0x30000000. Verify RAMH readback,
   byte masks and wait states on a kit before testing BIOS execution.
3. Start with a user-supplied regional BIOS and pad input. The BIOS-only
   development profile admits a 512 KiB .bin through the first BIN entry
   (slot 2). A disc needs a separate runtime transport. Disc commands use
   EXT_BUS 0x34 and 0x35 (rtl/hps_ext.v), sector downloads use ioctl index
   bits 5:2 equal to 2, and backup storage uses virtual disk 0. Test disc
   audio and a save across restart with Sega Rally.

## Memory read regression

Use the FES Verilator queue with the port as the working directory. SHELL
names sources/misteross/boards/de25nano/mister_shell in the FES checkout,
and OBJ is an owned, empty build directory. The test drives CAS 3 data from
the external command pins, changes all four video addresses on each dot
and interleaves audio reads. The audio check uses a fixed next-dot deadline.
The controller clears the pending bit when a command is accepted, ahead
of the returning data. It does not expose a response-valid strobe.

```sh
verilator --binary --timing -Wno-fatal --top-module sdr_tb --Mdir "$OBJ" \
  fes/test_sdram.sv rtl/sdram1.sv "$SHELL/sys/fes_sdram_capture.v" "$SHELL/sys/altddio_out.v"
for pair in 4365:7143 4651:7442 4685:7207 4396:7473; do
  "$OBJ/Vsdr_tb" +half="${pair%:*}" +high="${pair#*:}" || exit 1
done
```

The two arguments are half the controller period and the capture edge
offset in ps. They come from the fitted count plan rounded to whole ps.
This chip model covers reads only. It cannot certify board margin.

## FES pixel path

The independent filter in fes/pixel_filter.sv applies a horizontal 1:2:1
average to each component when Composite Blend is on. At an active line
boundary it repeats the edge colour, excluding blanking. Sync, blanking and
field go through the same registers during bypass. The regression in
fes/test_pixels.cpp checks those sidebands during gaps in pixel enable,
active line boundaries, vertical blanking and changes in the blend control.

## FES rate enables

The requirements for fes/saturn_rate.sv come from the four consumer rates
and the Saturn dot-clock table. An enabled source tick contributes the
target rate in Hz. A pulse spends one source rate, retaining the remainder.
This gives 45.1584 MHz from the video clock and 4 MHz, 40 MHz and 176.4 kHz
from those ticks. The module starts at zero credit and keeps its credit on
a region change. No upstream divider implementation is used. This is an
independent implementation in the port worktree, without personnel separation.
The test in fes/test_rate.cpp counts ticks, stalls and rate changes.

## SH-2 firmware probe

The simulation-only CPU is an exact copy of the nine GPL-3.0-or-later
synthesis modules in fes/sh2 at fes-system/MegaCD_MiSTer commit
d59b20d05de5e7b83ef631c4561aa859c8051b68 (tree
afb242c96882a2f32f4f2d0dcdc81f7dc2c75c9c). FES supplies the boot target and
probe under the same licence. The board project still uses the upstream
SH instances. The probe has one primary CPU and stops at the first access
outside its ROM. It models neither the secondary CPU nor any response
from the Saturn motherboard. It compares each executed opcode to a private
512 KiB BIOS, checks both reset vectors in big-endian bus order, and inserts
stalls. The expected boundary was observed on eight BIOS files. This is a
regression point, not confirmation of the correct peripheral sequence.

Run the following inside a Verilator lease from the port root. Set OBJ to
a fresh, owned build directory and BIOS to the local path of the BIOS.

```sh
verilator --cc --exe --build -j 3 -Wno-PINMISSING --top-module fes_saturn_boot_probe \
  --Mdir "$OBJ" fes/sh2/*.sv fes/boot_rom_bridge.sv fes/boot_probe.sv "$PWD/fes/test_boot.cpp"
"$OBJ/Vfes_saturn_boot_probe" "$BIOS"
```

## Source selection

The console configuration instantiates CART. Only STV_BUILD selects STV_CART,
STVIO and their protection and DSP dependencies. Both arcade projects include
fes/stv.qip separately. The shared top still mentions the EEPROM image, so
the licence inventory retains it. No instantiated module needs the standalone
mlab entity. Intel MLAB RAM block attributes are independent of that entity.

## Sound CPU provenance

The FX68K source notice, rtl/FX68K/fx68k.txt, identifies the author, core
and GPL terms. The three SystemVerilog entries use the same evidence as
the Mega-CD port. The two memory images still need separate evidence.

## Publication

The initial scan found 80 missing licence declarations and five unlisted
memory images. The single-module project now lists 77 inputs. 68 still need
licence evidence, including the five images. Track provenance in
fes/licenses.json and rerun the gate before publication.
