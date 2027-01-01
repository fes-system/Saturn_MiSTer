#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run the test image in a minimal SH-2 interpreter and check the CPU bus.

Only the instructions used by the chart are supported. This does not model
a console. It independently checks the reset PC, loads, branches and stores.
"""
import argparse
import hashlib
from pathlib import Path
import struct


def require(expression, detail):
    if not expression:
        raise ValueError(detail)


def signed(value, bits):
    return value - (1 << bits) if value >= (1 << (bits - 1)) else value


def check(image, channels=False):
    require(len(image) == 524288, 'expected a 512 KiB binary image')
    pc, stack, warm, top = struct.unpack_from('>4I', image)
    require(pc == warm == 0x1000 and stack == top == 0x060ff000, 'incorrect vectors')
    vram = bytearray(b'\xcd' * 114688)
    palette = bytearray(512)
    registers, gpio = {}, {}
    polls = []
    status = []
    stores = [[], []]
    colors = []
    commands = []
    sound = []
    flags = []
    sequence = [15, 7, 7, 15, 11, 11, 15, 3, 15]
    enabled = False

    def load(address, size):
        if address == 0x25f80004 and size == 2:
            require(not enabled, 'TVSTAT outside startup')
            value = (0, 4, 3, 8)[len(status)]
            status.append(value)
            return value
        if address == 0x20100075 and size == 1:
            require(enabled and gpio == {0x79: 0x60, 0x7d: 1, 0x75: 0x20}, 'pad GPIO')
            val = sequence[len(polls)]
            polls.append(val)
            return val | 0x30
        require(not (address % size) and address >> 19 in (0x400, 0), 'invalid ROM read')
        off = address & 0x7ffff
        return int.from_bytes(image[off:off+size], 'big')

    def save(address, value, size):
        nonlocal enabled
        require(address % size == 0, 'unaligned write')
        value &= (1 << (8 * size)) - 1
        if 0x25a10000 <= address < 0x25a11000:
            require(not enabled and size == 4 and len(commands) == 1, 'sound RAM sequence')
            require(address == 0x25a10000 + len(sound) * 4, 'sound RAM order')
            sound.append(value)
        elif 0x25b00000 <= address < 0x25b00800:
            if enabled:
                require(address == 0x25b00016 and size == 2, 'runtime sound command')
                flags.append((len(polls), value))
            else:
                commands.append((address - 0x25b00000, size, value, len(sound)))
        elif address in (0x20100079, 0x2010007d, 0x20100075):
            require(size == 1 and not enabled, 'GPIO access')
            gpio[address & 127] = value
        elif 0x25f80000 <= address < 0x25f80120:
            require(size in (2, 4) and not enabled, 'display register')
            for n in range(size // 2):
                off = (address & 0x1ff) + 2 * n
                registers[off] = (value >> (8 * size - 16 * (n + 1))) & 65535
            if address == 0x25f80000 and value:
                require(status == [0, 4, 3, 8], 'display switched on outside vertical blanking')
                enabled = True
                want = {x: 0 for x in range(16, 0x120, 2)}
                want.update({0: 0x8000, 14: 0, 0x20: 0x101, 0x28: 0x12, 0xf8: 3})
                require(registers == want, 'VDP2 configuration')
                require(vram == image[65536:65536+len(vram)], 'bitmap copy')
                require(palette == image[8192:8704], 'palette copy')
        else:
            require(size == 4, 'external write')
            for i, (start, storage) in enumerate(((0x25e00000, vram), (0x25f00000, palette))):
                offset = address - start
                if 0 <= offset <= len(storage) - 4:
                    if enabled:
                        require(address == 0x25f00004, 'unintended runtime write')
                        colors.append((len(polls), value))
                    else:
                        stores[i].append(offset)
                    storage[offset:offset+4] = value.to_bytes(4, 'big')
                    return
            raise ValueError('unknown store')

    r = [0] * 16
    r[15] = stack
    t, pending = 0, None
    for steps in range(170000):
        insn = load(pc, 2)
        nxt = pc + 2 if pending is None else pending
        pending = None
        group, n, m, low = (insn >> 12, (insn >> 8) & 15, (insn >> 4) & 15, insn & 15)
        imm = insn & 255
        if group == 13:
            r[n] = load(((pc + 4) & ~3) + imm * 4, 4)
        elif group == 14:
            r[n] = signed(imm, 8)
        elif group == 7:
            r[n] += signed(imm, 8)
        elif group == 6 and low == 3:
            r[n] = r[m]
        elif group == 6 and low in (0, 1, 2, 6):
            if low == 0 and len(polls) == len(sequence):
                break
            r[n] = load(r[m], {0: 1, 1: 2, 2: 4, 6: 4}[low])
            if low == 6 and n != m:
                r[m] += 4
        elif group == 5:
            r[n] = load(r[m] + 4 * low, 4)
        elif group == 2 and low in (0, 1, 2):
            save(r[n], r[m], 1 << low)
        elif group == 4 and imm == 0x10:
            r[n] -= 1
            t = r[n] == 0
        elif group == 3 and low == 0:
            t = r[n] == r[m]
        elif insn >> 8 == 0xc8:
            t = (r[0] & imm) == 0
        elif insn >> 8 in (0x89, 0x8b):
            if t == (insn >> 8 == 0x89):
                nxt = pc + 4 + signed(imm, 8) * 2
        elif group == 10:
            pending = pc + 4 + signed(insn & 4095, 12) * 2
        elif insn != 9:
            raise ValueError(f'unsupported instruction {insn:04x} at {pc:08x}')
        r[n] &= 0xffffffff
        pc = nxt
    else:
        raise ValueError('execution limit')
    require(polls == sequence, 'input polling')
    for records, size in zip(stores, (len(vram), len(palette))):
        require(records == list(range(0, size, 4)), 'write order')
    idle, right, left = struct.unpack_from('>3I', image, 0x2400)
    require(idle >> 16 == idle & 65535 and right >> 16 == left & 65535 == idle & 65535
            and left >> 16 == right & 65535 != idle & 65535, 'indicator independence')
    require(colors == [(1, idle), (2, right), (4, idle), (5, left), (7, idle),
                       (8, right), (9, idle)], 'right, left and release')
    if not channels:
        require(not (sound or commands or flags), 'unexpected audio access')
        return steps, len(colors)
    require(commands == [(1024, 2, 0x0200, 0),
                         (0, 4, 0x00210000, 1024), (4, 4, 2048, 1024),
                         (8, 4, 0x001f3c1f, 1024), (12, 4, 0x01000000, 1024),
                         (16, 4, 0, 1024), (20, 4, 0xe000, 1024),
                         (0, 2, 0x1821, 1024), (1024, 2, 0x020f, 1024)], 'SCSP voice')
    require(flags == [(1, 0xe000), (2, 0xef00), (4, 0xe000), (5, 0xff00),
                      (7, 0xe000), (8, 0xef00), (9, 0xe000)], 'pan order')
    sent = struct.pack('>1024I', *sound)
    require(image[0x4000:0x5000] == sent, 'sound copy')
    data = struct.unpack('>2048h', sent)
    require(set(data) == {-1024, 1024} and sum(data) == 0, 'sample safety')
    require(900 < sum(a != b for a,b in zip(data, data[1:])) < 1150, 'sample transitions')
    return steps, len(colors)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('image', type=Path)
    parser.add_argument('--channels', action='store_true', help='check the sound test image')
    args = parser.parse_args()
    image = args.image.read_bytes()
    steps, changes = check(image, args.channels)
    print(f'{steps} instructions. Both reset vectors, 28,672 video writes, 128 palette writes and {changes} indicator changes passed.')
    if args.channels:
        print('1,024 audio writes, voice setup and pan changes passed.')
    print(hashlib.sha256(image).hexdigest())


if __name__ == '__main__':
    main()
