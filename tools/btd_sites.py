#!/usr/bin/env python3
"""Cut bluetoothd patch patterns out of a real /usr/sbin/bluetoothd.

bluetoothd's LE advertising stack is gated on its own chipset classification,
not on what the controller reports, and a third-party controller is chipset 0,
so the gate never opens (docs/SEQUOIA.md). The two capability queries below are
answered at their call sites instead:

    test al, al                 ; 84 c0        the chipset check's result
    je  <unsupported path>      ; 0f 84 rel32  -> NOP NOP NOP NOP NOP NOP
    call <capability getter>    ; e8 rel32
    mov rcx, [rax]
    mov rdi, rax
    call qword ptr [rcx+slot]   ; ff 91 slot32 -> mov eax, 1 ; nop
    mov r14d, eax               ; 41 89 c6

`slot` is the vtable entry of the "advertising sets supported" query
(0x7c0 on Sequoia 15.8.x, 0x918 on Tahoe) or of the "extended scans
supported" query (0x848 / 0x9a8). The call displacement and both call targets
are kept byte-for-byte; only the branch and the capability call change.

Usage:
    tools/btd_sites.py /path/to/bluetoothd --build 24H241 \\
        --os "Sequoia 15.8.3" -o src/plugin/btd_patterns_sequoia.hpp

The tool proves its own output: every pattern it writes must occur exactly
once in the x86_64 __text section, and the replacement must have the same
length and the same bytes outside the two edited fields. It refuses to write a
header when a site is missing, ambiguous, or already patched.
"""

import argparse
import hashlib
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
LC_SEGMENT_64 = 0x19
CPU_TYPE_X86_64 = 0x01000007

# vtable slots of the two capability queries, per macOS family. The slot is
# part of the pattern, so a set can only match the build it came from.
SLOTS = {
    "sequoia": (0x7C0, 0x848),
    "tahoe": (0x918, 0x9A8),
}

WILD = None


class PatternError(Exception):
    pass


def read_macho_x86_64_text(path):
    """Return (text_bytes, file_offset) for the x86_64 __TEXT,__text."""
    with open(path, "rb") as f:
        blob = f.read()

    def slice_bounds(buf, base=0):
        magic = struct.unpack_from(">I", buf, base)[0]
        if magic in (FAT_MAGIC, FAT_MAGIC_64):
            nfat = struct.unpack_from(">I", buf, base + 4)[0]
            is64 = magic == FAT_MAGIC_64
            entry = 32 if is64 else 20
            for i in range(nfat):
                off = base + 8 + i * entry
                cputype = struct.unpack_from(">i", buf, off)[0]
                if is64:
                    offset, size = struct.unpack_from(">QQ", buf, off + 8)
                else:
                    offset, size = struct.unpack_from(">II", buf, off + 8)
                if cputype == CPU_TYPE_X86_64:
                    return offset, size
            raise PatternError("no x86_64 slice in this universal binary")
        magic_le = struct.unpack_from("<I", buf, base)[0]
        if magic_le != MH_MAGIC_64:
            raise PatternError("not a thin 64-bit Mach-O (or a fat one)")
        return base, len(buf) - base

    start, size = slice_bounds(blob)
    magic, cputype = struct.unpack_from("<I i", blob, start)
    ncmds = struct.unpack_from("<I", blob, start + 16)[0]
    p = start + 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<I I", blob, p)
        if cmd == LC_SEGMENT_64:
            segname = blob[p + 8:p + 24].rstrip(b"\0").decode("ascii", "replace")
            fileoff, filesize = struct.unpack_from("<Q Q", blob, p + 40)
            nsects = struct.unpack_from("<I", blob, p + 64)[0]
            sp = p + 72
            for _ in range(nsects):
                sectname = blob[sp:sp + 16].rstrip(b"\0").decode("ascii", "replace")
                csegname = blob[sp + 16:sp + 32].rstrip(b"\0").decode("ascii", "replace")
                addr, ssize, soff = struct.unpack_from("<Q Q I", blob, sp + 32)
                if segname == "__TEXT" and sectname == "__text" and csegname == "__TEXT":
                    return blob[soff:soff + ssize], soff
                sp += 80
        p += cmdsize
    raise PatternError("no __TEXT,__text section")


CALL_DISP = range(9, 13)   # the e8 rel32 of the call between the two calls


def mask_for(pattern):
    """Wildcards only on the call displacement: a family of builds differs
    there and nowhere else, and the byte is kept when the patch is written."""
    return [0xFF if pattern[i] is None else 0x00 for i in range(len(pattern))]


def find_all_masked(text, pattern, mask):
    hits = []
    plen = len(pattern)
    for i in range(0, len(text) - plen + 1):
        for j in range(plen):
            if mask[j] == 0x00 and pattern[j] is not None and text[i + j] != pattern[j]:
                break
        else:
            hits.append(i)
    return hits


def find_all(text, pattern):
    hits = []
    plen = len(pattern)
    for i in range(0, len(text) - plen + 1):
        for j, want in enumerate(pattern):
            if want is not None and text[i + j] != want:
                break
        else:
            hits.append(i)
    return hits


def site_pattern(slot):
    """The 28-byte window described in the module docstring.

    Only the call between the two calls is a wildcard: it is the one byte run
    that differs between builds of the same macOS family (measured: 15.7.9
    sends c0 4c f9 ff where 15.8.3 sends 10 4c f9 ff, and nothing else in the
    window moves). The branch displacement stays exact, so the pattern cannot
    drift onto an unrelated jump."""
    return [
        0x84, 0xC0,
        0x0F, 0x84, 0x38, 0x01, 0x00, 0x00,
        0xE8, WILD, WILD, WILD, WILD,
        0x48, 0x8B, 0x08,
        0x48, 0x89, 0xC7,
        0xFF, 0x91, slot & 0xFF, (slot >> 8) & 0xFF, 0x00, 0x00,
        0x41, 0x89, 0xC6,
    ]


def replacement_for(window):
    out = bytearray(window)
    out[2:8] = [0x90] * 6           # je -> nop x6, fall through
    out[19:25] = [0xB8, 1, 0, 0, 0, 0x90]  # call [rcx+slot] -> mov eax,1 ; nop
    return bytes(out)


def c_array(name, data):
    lines = []
    for i in range(0, len(data), 12):
        chunk = ", ".join("0x%02x" % b for b in data[i:i + 12])
        lines.append("\t" + chunk + ",")
    body = "\n".join(lines).rstrip(",")
    return "static const uint8_t %s[] = {\n%s\n};" % (name, body)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("binary", help="thin x86_64 or universal bluetoothd")
    ap.add_argument("--os", default="Sequoia 15", help='e.g. "Sequoia 15.8.3"')
    ap.add_argument("--build", default="unknown", help="e.g. 24H241")
    ap.add_argument("--family", choices=sorted(SLOTS), default="sequoia")
    ap.add_argument("-o", "--output", help="header to write (default: stdout)")
    ap.add_argument("--check-only", action="store_true",
                    help="report the sites and exit without writing a header")
    args = ap.parse_args()

    with open(args.binary, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()

    text, text_off = read_macho_x86_64_text(args.binary)
    adv_slot, scan_slot = SLOTS[args.family]
    sites = [("ext-adv", adv_slot), ("ext-scan", scan_slot)]

    found = []
    for what, slot in sites:
        pat = site_pattern(slot)
        hits = find_all(text, pat)
        if len(hits) != 1:
            raise PatternError("%s: %d matches for slot 0x%x (need exactly 1); "
                               "this build is not the one the tool knows"
                               % (what, len(hits), slot))
        off = hits[0]
        window = bytes(text[off:off + len(pat)])
        repl = replacement_for(window)
        mask = bytes(mask_for(pat))
        found.append((what, slot, off, window, repl, mask))
        print("%-8s slot 0x%03x  __text+0x%06x (file 0x%x)  %s"
              % (what, slot, off, text_off + off, window.hex()))

    # Every pattern must be unique in the whole text section, not just at its
    # first hit, and the two sites must not overlap. The masked pattern is
    # checked too: it is the one the kext applies, and it is wider than the
    # build's own bytes on purpose.
    for i, (what, slot, off, window, repl, mask) in enumerate(found):
        if find_all(text, list(window)) != [off]:
            raise PatternError("%s: window not unique" % what)
        if find_all_masked(text, list(window), mask) != [off]:
            raise PatternError("%s: the masked window is not unique in this build; "
                               "another site has the same shape, so the family "
                               "pattern cannot be used" % what)
        if len(repl) != len(window) or len(mask) != len(window):
            raise PatternError("%s: replacement or mask changes length" % what)
        for j, other in enumerate(found):
            if i != j and not (off + len(window) <= other[2] or other[2] + len(window) <= off):
                raise PatternError("%s overlaps %s" % (what, other[0]))

    if args.check_only:
        print("ok: both sites unique, no overlap; sha256 %s" % digest)
        return 0

    set_id = "%s (%s)" % (args.os, args.build)
    out = []
    out.append("/* SPDX-License-Identifier: MIT */")
    out.append("/* Generated by tools/btd_sites.py -- do not edit by hand.")
    out.append(" *")
    out.append(" * Source: /usr/sbin/bluetoothd, x86_64 slice")
    out.append(" * SHA-256: %s" % digest)
    out.append(" * Build:   %s" % set_id)
    out.append(" * Family:  %s (vtable slots 0x%x, 0x%x)"
               % (args.family, adv_slot, scan_slot))
    out.append(" *")
    out.append(" * Each pattern was checked to occur exactly once in __TEXT,__text,")
    out.append(" * once more with the call displacement masked, and the two sites do")
    out.append(" * not overlap. Only the displacement is masked, so the patch is not")
    out.append(" * tied to this one build: the byte in the page is kept as it was.")
    out.append(" */")
    out.append("#pragma once")
    out.append("")
    out.append("#include <stdint.h>")
    out.append("")
    out.append("namespace BTD {")
    out.append("")
    out.append('#define BTD_SEQUOIA_SET_ID "%s"' % set_id)
    out.append("")
    for what, slot, off, window, repl, mask in found:
        tag = "".join(w.capitalize() for w in what.split("-"))
        out.append("/* %s, __text+0x%x, vtable slot 0x%x */" % (what, off, slot))
        out.append(c_array("kSequoia%sFind" % tag, window))
        out.append(c_array("kSequoia%sMask" % tag, mask))
        out.append(c_array("kSequoia%sRepl" % tag, repl))
        out.append("static_assert(sizeof(kSequoia%sFind) == sizeof(kSequoia%sRepl) &&"
                   % (tag, tag))
        out.append("              sizeof(kSequoia%sFind) == sizeof(kSequoia%sMask),"
                   % (tag, tag))
        out.append('              "a patch changes length");')
        out.append("")
    out.append("static const Patch kSequoiaPatches[] = {")
    for what, slot, off, window, repl, mask in found:
        tag = "".join(w.capitalize() for w in what.split("-"))
        out.append('\t{ kSequoia%sFind, kSequoia%sMask, kSequoia%sRepl,'
                   % (tag, tag, tag))
        out.append('\t  sizeof(kSequoia%sFind), "%s" },' % (tag, what))
    out.append("};")
    out.append("")
    out.append("} // namespace BTD")
    out.append("")
    header = "\n".join(out)

    if args.output:
        with open(args.output, "w") as f:
            f.write(header)
        print("wrote %s (%d sites, sha256 %s)" % (args.output, len(found), digest[:16]))
    else:
        print(header)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except PatternError as e:
        print("btd_sites: %s" % e, file=sys.stderr)
        sys.exit(1)