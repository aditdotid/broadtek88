#!/usr/bin/env python3
"""Fail the build when the kext links with one of *our own* symbols undefined.

A kext link allows undefined symbols (that is how `_lilu` stays unresolved until
Lilu provides it at load). The price is that a translation unit left out of the
build, or a name mangled differently from its definition, produces a kext that
links fine, ships fine, and is then refused by OpenCore at boot:

    OC: Prelinked injection BroadTek.kext (...) - Invalid Parameter

which is exactly what happened when src/core/bt_page.c was in CORE_SRCS but not
OBJ. This check makes that failure loud and local instead of a boot-time mystery.

Usage: tools/check-undefined.py build/out/BroadTek.kext/Contents/MacOS/BroadTek
"""

import re
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
LC_SYMTAB = 0x2
LC_SEGMENT_64 = 0x19

# A symbol belongs to this project when its name mentions one of these stems,
# mangled or not ("_bt_page_apply", "__Z13bt_page_applyPhm...", "kern_"...).
OURS = ("bt_", "bt_page", "BroadTek", "kern_", "onCsValidatePage")


def slices(blob):
    if struct.unpack_from(">I", blob, 0)[0] == FAT_MAGIC:
        nfat = struct.unpack_from(">I", blob, 4)[0]
        for i in range(nfat):
            off, size = struct.unpack_from(">II", blob, 8 + i * 20)
            yield blob[off:off + size]
    else:
        yield blob


def undef_symbols(macho):
    magic, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", macho, 0)
    if magic != MH_MAGIC_64:
        raise ValueError("not a thin 64-bit Mach-O")
    p = 32
    symoff = nsyms = stroff = 0
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", macho, p)
        if cmd == LC_SYMTAB:
            symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", macho, p + 8)
        p += cmdsize
    out = set()
    for i in range(nsyms):
        n_strx, n_type = struct.unpack_from("<IB", macho, symoff + i * 16)
        if (n_type & 0x0E) != 0x00:      # not N_UNDF
            continue
        end = macho.index(b"\0", stroff + n_strx)
        out.add(macho[stroff + n_strx:end].decode("ascii", "replace"))
    return out


def demangle(name):
    """Good enough for the complaint: pull the words out of a C++ name."""
    return " ".join(re.findall(r"[A-Za-z_][A-Za-z0-9_]{2,}", name))


def main():
    if len(sys.argv) != 2:
        print("usage: check-undefined.py <kext executable>", file=sys.stderr)
        return 2
    blob = open(sys.argv[1], "rb").read()
    bad = []
    count = 0
    for macho in slices(blob):
        und = undef_symbols(macho)
        count = max(count, len(und))
        for sym in sorted(und):
            if any(stem in sym for stem in OURS):
                bad.append(sym)

    if bad:
        print("check-undefined: the kext links with its own symbols undefined:")
        for sym in bad:
            print("    %s   (%s)" % (sym, demangle(sym)))
        print("  A translation unit is probably missing from OBJS in the Makefile,")
        print("  or a C function is declared without extern \"C\" in a C++ caller.")
        return 1
    print("check-undefined: %d undefined symbol(s), none of them ours" % count)
    return 0


if __name__ == "__main__":
    sys.exit(main())