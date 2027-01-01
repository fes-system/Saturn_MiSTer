#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build a standalone FES Saturn test image. No external files or assembler."""
import argparse
import hashlib
from pathlib import Path
import struct

START = 0x1000
PALETTE = 0x2000
STATES = 0x2400
BITMAP = 0x10000
VDP2 = 0x25F80000
SMPC = 0x20100000


class Program:
    """Small SH-2 emitter for the instructions used by the display test."""
    def __init__(self):
        self.words = []
        self.labels = {}
        self.branches = {}
        self.loads = {}

    def put(self, *values):
        self.words.extend(values)

    def label(self, name):
        if name in self.labels:
            raise ValueError(name)
        self.labels[name] = len(self.words)

    def jump(self, opcode, name):
        self.branches[len(self.words)] = name
        self.put(opcode)

    def load(self, reg, value):
        self.loads[len(self.words)] = value
        self.put(0xD000 | reg << 8)  # MOV.L @(disp,PC),Rn

    def write(self, dest, value, byte=False):
        self.load(1, dest)
        self.load(0, value)
        self.put(0x2100 if byte else 0x2101)  # MOV.B or MOV.W R0,@R1

    def copy(self, name, source, dest, size):
        self.load(1, dest)
        self.load(2, 0x20000000 + source)
        self.load(3, size // 4)
        self.label(name)
        self.put(0x6026, 0x2102, 0x7104, 0x4310)  # MOV.L @R2+,R0 / MOV.L R0,@R1 / ADD #4,R1 / DT R3
        self.jump(0x8B00, name)  # BF

    def finish(self):
        for i, label in self.branches.items():
            disp = self.labels[label] - i - 2
            if not -128 <= disp < 128:
                raise ValueError("branch out of reach")
            self.words[i] |= disp & (0xFFF if self.words[i] == 0xA000 else 0xFF)
        if len(self.words) & 1:
            self.put(0x0009)
        pool = {}
        for i, value in self.loads.items():
            if value not in pool:
                pool[value] = len(self.words) // 2
                self.put(value >> 16, value & 0xFFFF)
            disp = pool[value] - (i // 2 + 1)
            if not 0 <= disp < 256:
                raise ValueError("literal out of reach")
            self.words[i] |= disp
        return struct.pack('>' + 'H' * len(self.words), *self.words)


SOUND = 0x25B00000
BYTES = 4096
SAMPLES = 0x4000
SLOT = 0x3000
MAGNITUDE = 1024


def noise():
    # Deterministic two-level noise at about -30 dBFS. Each complete period
    # has zero DC. The second half has the opposite sign of the first.
    seed = 41
    values = []
    for _ in range(BYTES // 4):
        seed = (1664525 * seed + 1013904223) & 0xFFFFFFFF
        values.append(MAGNITUDE if seed >> 31 else -MAGNITUDE)
    return values + [-value for value in values]


def program(channels):
    p = Program()
    p.write(VDP2, 0)
    p.write(VDP2 + 14, 0)
    # Clear all write-only plane, priority, scroll and colour registers.
    p.load(1, VDP2 + 0x10)
    p.put(0xE000, 0xE344)  # MOV #0,R0 / MOV #68,R3
    p.label('clear')
    p.put(0x2102, 0x7104, 0x4310)
    p.jump(0x8B00, 'clear')
    p.copy('colours', PALETTE, 0x25F00000, 512)
    p.copy('image', BITMAP, 0x25E00000, 512 * 224)
    p.write(VDP2 + 0x28, 0x12)   # 512x256, indexed colour
    p.write(VDP2 + 0xF8, 3)      # NBG0 priority
    p.write(VDP2 + 0x20, 0x101)  # NBG0 enabled, opaque
    p.write(SMPC + 0x79, 0x60, True)
    p.write(SMPC + 0x7D, 1, True)
    p.write(SMPC + 0x75, 0x20, True)
    if channels:
        # Disable the master while loading the waveform and configuring voice 0.
        p.write(SOUND + 0x400, 0x0200)
        p.copy('samples', SAMPLES, 0x25A10000, BYTES)
        p.copy('setup', SLOT, SOUND, 24)
        p.write(SOUND, 0x1821)  # Execute key-on, looping 16-bit samples at 0x10000.
        p.write(SOUND + 0x400, 0x020F)
    # Switch on during blanking so the first active field starts at row 0.
    p.load(1, VDP2 + 4)
    p.label('blank')
    p.put(0x6011, 0xC808)        # MOV.W @R1,R0 / TST #8,R0
    p.jump(0x8900, 'blank')
    p.write(VDP2, 0x8000)         # 320x224 progressive
    p.load(6, SMPC + 0x75)
    p.load(7, 0x25F00004)
    p.load(8, 0x20000000 + STATES)
    if channels:
        p.load(1, SOUND + 0x16)
    p.put(0xE5FF)                # MOV #-1,R5
    p.label('poll')
    p.put(0x6060, 0xC808)        # MOV.B @R6,R0 / TST #8,R0
    p.jump(0x8900, 'right')      # active low
    p.put(0xC804)
    p.jump(0x8900, 'left')
    p.put(0x6482)                # MOV.L @R8,R4
    if channels:
        p.load(0, 0xE000)
    p.jump(0xA000, 'update')
    p.put(0x0009)                # delay slot
    p.label('right')
    p.put(0x5481)                # MOV.L @(4,R8),R4
    if channels:
        p.load(0, 0xEF00)
    p.jump(0xA000, 'update')
    p.put(0x0009)
    p.label('left')
    p.put(0x5482)                # MOV.L @(8,R8),R4
    if channels:
        p.load(0, 0xFF00)
    p.label('update')
    p.put(0x3540)                # CMP/EQ R4,R5
    p.jump(0x8900, 'poll')
    if channels:
        p.put(0x2101)            # MOV.W R0,@R1 updates pan
    p.put(0x2742, 0x6543)        # MOV.L R4,@R7 / MOV R4,R5
    p.jump(0xA000, 'poll')
    p.put(0x0009)
    return p.finish()


# Each small character is described by seven original five-bit rows.
FONT = {
    '0': [14,17,19,21,25,17,14], '1': [4,12,4,4,4,4,14],
    '2': [14,17,1,2,4,8,31], '3': [30,1,1,14,1,1,30],
    '4': [2,6,10,18,31,2,2], '5': [31,16,30,1,1,17,14],
    '6': [14,16,16,30,17,17,14], '7': [31,1,2,2,4,4,4],
    '8': [14,17,17,14,17,17,14], '9': [14,17,17,15,1,1,14],
    'A': [14,17,17,31,17,17,17], 'B': [30,17,17,30,17,17,30],
    'C': [15,16,16,16,16,16,15], 'D': [30,17,17,17,17,17,30],
    'E': [31,16,16,30,16,16,31], 'F': [31,16,16,30,16,16,16],
    'G': [15,16,16,19,17,17,15], 'H': [17,17,17,31,17,17,17],
    'I': [14,4,4,4,4,4,14], 'K': [17,18,20,24,20,18,17],
    'L': [16,16,16,16,16,16,31], 'M': [17,27,21,21,17,17,17],
    'N': [17,25,21,19,17,17,17], 'O': [14,17,17,17,17,17,14],
    'P': [30,17,17,30,16,16,16], 'R': [30,17,17,30,20,18,17],
    'S': [15,16,16,14,1,1,30], 'T': [31,4,4,4,4,4,4],
    'U': [17,17,17,17,17,17,14], 'V': [17,17,17,17,17,10,4],
    'X': [17,17,10,4,10,17,17], '/': [1,1,2,4,8,16,16],
    ' ': [0]*7,
}


def chart():
    result = bytearray([1]) * (512 * 224)

    def box(x, y, w, h, color):
        if not (0 <= x < x+w <= 320 and 0 <= y < y+h <= 224):
            raise ValueError('rectangle outside display')
        for r in range(y, y+h):
            result[512*r+x:512*r+x+w] = bytes([color])*w

    def text(x, y, label, color, size=1):
        for c in label:
            for j, row in enumerate(FONT[c]):
                for i in range(5):
                    if row & (16 >> i):
                        box(x+i*size, y+j*size, size, size, color)
            x += 6*size

    # A thin border and corner ticks reveal any cropping at native resolution.
    for y in (0, 223):
        box(0,y,320,1,5)
    for x in (0,319):
        box(x,0,1,224,5)
    for x in (4,308):
        for y in (4,219):
            box(x,y,8,1,6)
    for x in (4,315):
        for y in (4,212):
            box(x,y,1,8,6)
    text(16,16,'FES',6,2)
    box(61,14,1,18,5)
    text(73,16,'DE25 / SATURN',4,2)
    text(251,20,'TEST 01',7)
    box(16,42,288,1,5)
    text(16,55,'VDP2',4)
    text(248,55,'320 X 224',7)
    for i in range(8):
        box(16+36*i,71,36,43,8+i)
    for i in range(32):
        box(16+9*i,118,9,13,16+i)
    for x in range(0,288,2):
        box(16+x,135,1,6,4)
    text(16,157,'SMPC',4)
    text(222,157,'HOLD A DIRECTION',7)
    for x,entry,sgn in [(16,2,-1),(164,3,1)]:
        box(x,174,140,34,entry)
        for n in range(9):
            box(x+20+sgn*(4-abs(n-4)),187+n,3,1,4)
    text(63,184,'LEFT',4,2)
    text(206,184,'RIGHT',4,2)
    return result


def make(channels=False):
    def rgb(r,g,b):
        return r | (g << 5) | (b << 10)

    idle = rgb(4,7,11)
    active = rgb(0,16,14)
    palette = [0,rgb(1,2,4),idle,idle,rgb(30,31,31),rgb(7,10,15),rgb(5,28,24),rgb(18,21,24)]
    palette += [rgb(r,g,b) for r,g,b in [
        (31,31,31),(31,31,0),(0,31,31),(0,31,0),(31,0,31),(31,0,0),(0,0,31),(0,0,0)]]
    palette += [rgb(i,i,i) for i in range(32)]
    image = bytearray(512*1024)
    # Power-on and manual reset each enter the same code.
    struct.pack_into('>4I',image,0,START,0x060FF000,START,0x060FF000)
    code = program(channels)
    if len(code) > PALETTE-START:
        raise ValueError('program too large')
    image[START:START+len(code)] = code
    struct.pack_into('>'+str(len(palette))+'H',image,PALETTE,*palette)
    struct.pack_into('>6H',image,STATES,idle,idle,idle,active,active,idle)
    image[BITMAP:BITMAP+512*224] = chart()
    if channels:
        struct.pack_into('>6I', image, SLOT, 0x00210000, BYTES//2, 0x001F3C1F, 0x01000000, 0, 0xE000)
        struct.pack_into('>%dh' % (BYTES//2), image, SAMPLES, *noise())
    return bytes(image)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path, help='output .bin file')
    parser.add_argument('--check', action='store_true', help='check an existing image without writing it')
    parser.add_argument('--channels', action='store_true', help='also play low-level noise and test the pan register')
    args = parser.parse_args()
    image = make(args.channels)
    if args.check:
        if args.destination.read_bytes() != image:
            parser.error('image differs from the generated program')
    else:
        with args.destination.open('xb') as f:
            f.write(image)
    print(hashlib.sha256(image).hexdigest(), args.destination)


if __name__ == '__main__':
    main()
