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
   SDRAM1 uses the shell input cells and a falling-edge handoff to meet
   the original state[5] read schedule at all four settings.
2. Check both memory interfaces. The single-module path routes RAMH loads
   and stores to rtl/ddram.sv at byte base 0x30000000. Verify RAMH readback,
   byte masks and wait states on a kit before testing BIOS execution.
3. Start with a user-supplied regional BIOS and pad input. Disc commands use
   EXT_BUS 0x34 and 0x35 (rtl/hps_ext.v), sector downloads use ioctl index
   bits 5:2 equal to 2, and backup storage uses virtual disk 0. Test disc
   audio and a save across restart with Sega Rally.

## FES rate enables

The requirements for fes/saturn_rate.sv come from the four consumer rates
and the Saturn dot-clock table. An enabled source tick contributes the
target rate in Hz. A pulse spends one source rate, retaining the remainder.
This gives 45.1584 MHz from the video clock and 4 MHz, 40 MHz and 176.4 kHz
from those ticks. The module starts at zero credit and keeps its credit on
a region change. No upstream divider implementation is used. This is an
independent implementation in the port worktree, without personnel separation.
The test in fes/test_rate.cpp counts ticks, stalls and rate changes.

## Publication

The initial scan found 80 missing licence declarations and five unlisted
memory images. The single-module project now lists 88 inputs. 83 still need
licence evidence, including the five images. Track provenance in
fes/licenses.json and rerun the gate before publication.
