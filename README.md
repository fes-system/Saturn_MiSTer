**This is the [FES](https://github.com/fes-system/fes) version, for the DE25-Nano.** The work is on the `fes` branch of this fork of [MiSTer-devel/Saturn_MiSTer](https://github.com/MiSTer-devel/Saturn_MiSTer).

The FES build, `mister.saturn`, does not compile upstream's Saturn core. It is a separate GPL project in [fes/ports/mister.saturn](fes/ports/mister.saturn), in early development: it starts a Saturn BIOS that you supply, with picture, sound and a pad. It does not read discs or run games yet. [fes/README.md](fes/README.md) says what works.

The rest of this page is upstream's and describes the original core for MiSTer.

---

# [Sega Saturn](https://en.wikipedia.org/wiki/Sega_Saturn) for MiSTer

## Hardware Requirements

- 128 MB SDRAM Module (Primary)
- SDRAM Module of any size (32MB-128MB) (Secondary)

> **Note:** Dual SDRAM modules is recommended for better compatibility.

## Status

The core has matured substantially, with many games tested over the course of development.

Known issues and limitations are tracked in this repository's issue list rather than in a game-by-game list here.

