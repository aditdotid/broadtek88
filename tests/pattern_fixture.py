#!/usr/bin/env python3
"""Build a synthetic x86_64 Mach-O that looks like bluetoothd's __TEXT,__text.

The pattern cutter is tested against this instead of a real bluetoothd: Apple's
binary is not in the repository, and a fixture whose bytes we choose lets the
test say exactly what the tool must produce. Two sites are placed with made-up
call displacements, plus near-misses that must not match (a different vtable
slot, a different branch opcode).

    tests/pattern_fixture.py out.bin [--adv-slot 0x7c0] [--scan-slot 0x848] \
        [--adv-twice] [--no-scan]
"""

import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
CPU_TYPE_X86_64 = 0x01000007
CPU_SUBTYPE_X86_64_ALL = 0x3

HEADER = 32
SEGCMD = 72 + 80  # segment_64 + one section_64
TEXT_START = HEADER + SEGCMD


def site(slot, call_disp, branch_disp=0x138):
    return bytes([
        0x84, 0xC0,
        0x0F, 0x84,
        branch_disp & 0xFF, (branch_disp >> 8) & 0xFF, 0, 0,
        0xE8,
        call_disp & 0xFF, (call_disp >> 8) & 0xFF, (call_disp >> 16) & 0xFF, (call_disp >> 24) & 0xFF,
        0x48, 0x8B, 0x08,
        0x48, 0x89, 0xC7,
        0xFF, 0x91, slot & 0xFF, (slot >> 8) & 0xFF, 0x00, 0x00,
        0x41, 0x89, 0xC6,
    ])


def build(adv_slot=0x7C0, scan_slot=0x848, adv_twice=False, no_scan=False,
          adv_twin=False):
    text = bytearray(b"\x90" * 0x800)
    text[0x100:0x100 + 28] = site(adv_slot, 0x11223344)
    if adv_twice:
        text[0x180:0x180 + 28] = site(adv_slot, 0x55667788)
    if adv_twin:
        # Same shape, different call displacement, on another page. Unique
        # byte for byte, ambiguous once the displacement is masked -- which is
        # what the family pattern must refuse to be cut from.
        text[0x600:0x600 + 28] = site(adv_slot, 0x99AABBCC)
    if not no_scan:
        text[0x300:0x300 + 28] = site(scan_slot, 0x22334455)
    # Near-misses: a different slot and a different branch. Neither may match.
    text[0x400:0x400 + 28] = site(adv_slot + 4, 0x33445566)
    near = bytearray(site(adv_slot, 0x44556677))
    near[2] = 0x85  # jne instead of je
    text[0x500:0x500 + 28] = near

    ncmds = 1
    cmdsize = SEGCMD
    header = struct.pack("<I i i I I I I I", MH_MAGIC_64, CPU_TYPE_X86_64,
                         CPU_SUBTYPE_X86_64_ALL, 0x2, ncmds, cmdsize, 0, 0)
    text_addr = 0x100000000 + TEXT_START
    seg = struct.pack("<I I", LC_SEGMENT_64, SEGCMD) + b"__TEXT" + b"\0" * 10
    seg += struct.pack("<Q Q Q Q i i I I", 0x100000000, TEXT_START + len(text),
                       TEXT_START, len(text), 5, 5, 1, 0)
    sect = b"__text" + b"\0" * 10 + b"__TEXT" + b"\0" * 10
    sect += struct.pack("<Q Q I I I I I I I I", text_addr, len(text), TEXT_START, 4, 0, 0, 0x80000400, 0, 0, 0)
    out = header + seg + sect
    assert len(out) == TEXT_START, (len(out), TEXT_START)
    return out + bytes(text)


def main():
    out = sys.argv[1]
    adv_slot = int(sys.argv[sys.argv.index("--adv-slot") + 1], 0) if "--adv-slot" in sys.argv else 0x7C0
    scan_slot = int(sys.argv[sys.argv.index("--scan-slot") + 1], 0) if "--scan-slot" in sys.argv else 0x848
    with open(out, "wb") as f:
        f.write(build(adv_slot=adv_slot, scan_slot=scan_slot,
                      adv_twice="--adv-twice" in sys.argv,
                      adv_twin="--adv-twin" in sys.argv,
                      no_scan="--no-scan" in sys.argv))
    print(out)


if __name__ == "__main__":
    main()