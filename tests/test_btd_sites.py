#!/usr/bin/env python3
"""Test the bluetoothd pattern cutter against a synthetic Mach-O.

Run with: python3 tests/test_btd_sites.py
Needs only the standard library and the two scripts in this repository.
"""

import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SITES = os.path.join(ROOT, "tools", "btd_sites.py")
FIXTURE = os.path.join(HERE, "pattern_fixture.py")

failures = []


def check(name, ok, detail=""):
    print(("  ok   " if ok else "  FAIL ") + name + ((" -- " + detail) if detail and not ok else ""))
    if not ok:
        failures.append(name)


def run(args):
    return subprocess.run([sys.executable] + args, capture_output=True, text=True)


def make(tmp, name, flags=()):
    out = os.path.join(tmp, name)
    r = run([FIXTURE, out] + list(flags))
    assert r.returncode == 0, r.stderr
    return out


def arrays_from(header, name):
    m = re.search(r"static const uint8_t %s\[\] = \{(.*?)\};" % re.escape(name), header, re.S)
    assert m, "no array " + name
    return bytes(int(x, 16) for x in re.findall(r"0x([0-9a-fA-F]{2})", m.group(1)))


def main():
    with tempfile.TemporaryDirectory() as tmp:
        binary = make(tmp, "fake-bluetoothd")

        # 1. Both known sites are found and reported.
        r = run([SITES, binary, "--os", "Sequoia 15.8.3", "--build", "24H241",
                 "--check-only"])
        check("two sites found", r.returncode == 0, r.stderr)
        check("reports ext-adv", "ext-adv" in r.stdout)
        check("reports ext-scan", "ext-scan" in r.stdout)

        # 2. The generated header holds the exact bytes and the right edits.
        out = os.path.join(tmp, "patterns.hpp")
        r = run([SITES, binary, "--os", "Sequoia 15.8.3", "--build", "24H241", "-o", out])
        check("header written", r.returncode == 0, r.stderr)
        header = open(out).read()
        find = arrays_from(header, "kSequoiaExtAdvFind")
        repl = arrays_from(header, "kSequoiaExtAdvRepl")
        mask = arrays_from(header, "kSequoiaExtAdvMask")
        check("find is 28 bytes", len(find) == 28, str(len(find)))
        check("find carries the slot", find[21:25] == b"\xc0\x07\x00\x00", find.hex())
        check("find keeps the call displacement",
              find[9:13] == b"\x44\x33\x22\x11", find.hex())
        check("only the displacement is masked",
              mask[9:13] == b"\xff" * 4 and sum(1 for b in mask if b) == 4, mask.hex())
        check("the set uses the masked pattern",
              "{ kSequoiaExtAdvFind, kSequoiaExtAdvMask," in header)
        check("repl nops the branch", repl[2:8] == b"\x90" * 6, repl.hex())
        check("repl returns 1 instead of the call",
              repl[19:25] == b"\xb8\x01\x00\x00\x00\x90", repl.hex())
        keep = list(range(0, 2)) + list(range(8, 19)) + [25, 26, 27]
        unchanged = all(find[i] == repl[i] for i in keep)
        check("repl keeps everything else", unchanged)
        check("header names the build", "24H241" in header)
        check("header records a digest", re.search(r"SHA-256: [0-9a-f]{64}", header) is not None)

        # 3. A duplicated site is refused instead of patched twice.
        twice = make(tmp, "twice", ["--adv-twice"])
        r = run([SITES, twice, "--check-only"])
        check("duplicate site refused", r.returncode != 0 and "2 matches" in r.stderr,
              r.stdout + r.stderr)

        # 4. A missing site is refused instead of writing half a set.
        missing = make(tmp, "missing", ["--no-scan"])
        r = run([SITES, missing, "--check-only"])
        check("missing site refused", r.returncode != 0 and "0 matches" in r.stderr,
              r.stdout + r.stderr)

        # 5. The near-misses in the fixture never count as sites: the checker
        #    above would have failed with 3 matches if they did.
        r = run([SITES, binary, "--check-only"])
        check("near-misses ignored", r.returncode == 0, r.stderr)

        # 6. A site whose shape repeats with another call displacement is
        #    unique byte for byte but ambiguous masked, and the masked pattern
        #    is the one the kext applies: refuse rather than write it.
        twin = make(tmp, "twin", ["--adv-twin"])
        r = run([SITES, twin, "--check-only"])
        check("masked ambiguity refused",
              r.returncode != 0 and ("masked window is not unique" in r.stderr or
                                     "2 matches" in r.stderr),
              r.stdout + r.stderr)

    print()
    if failures:
        print("%d check(s) failed" % len(failures))
        return 1
    print("all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())