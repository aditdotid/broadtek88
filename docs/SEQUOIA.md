# The Sequoia backport

Upstream BroadTek targets macOS Tahoe 26.7.x: its `bluetoothd` patch bytes are
from 26.7.2/26.7.3 (25G332/25G342). This repository adds the same fix for
**macOS Sequoia 15.8.x** (15.8 / 15.8.1 / 15.8.2 / 15.8.3) on x86_64, which is
what this project's test machine runs.

## What actually differs between the two macOS versions

The mechanism is the same; the addresses are not. On Sequoia the chipset number
lives at `+0x2f8` of the chipset object (Tahoe: `+0x334`), and the two
capability queries sit in different vtable slots:

| | Sequoia 15.8.x | Tahoe 26.7.x |
|---|---|---|
| "advertising sets supported" query | slot `0x7c0` | slot `0x918` |
| "extended scans supported" query | slot `0x848` | slot `0x9a8` |
| chipset number in the chipset object | `+0x2f8` | `+0x334` |

The calls' displacement and everything around them differ per build, which is
why a set is cut per build rather than shared.

## How this repository patches it

Upstream replaces three capability **functions** with constants ("extended
advertising yes", "multiple advertising yes", "4 advertising instances").
Here, on Sequoia, the two capability **call sites** are edited instead:

```
test al, al                     ; 84 c0
je  <unsupported path>          ; 0f 84 rel32   -> NOP x6, fall through
call <capability getter>        ; e8 rel32      (kept)
mov rcx, [rax]                  ; 48 8b 08      (kept)
mov rdi, rax                    ; 48 89 c7      (kept)
call qword ptr [rcx+slot]       ; ff 91 slot32  -> mov eax, 1 ; nop
mov r14d, eax                   ; 41 89 c6      (kept)
```

Both edits are the same length as what they replace, so no instruction moves.
The chipset number is left at 0 and the USB transport is untouched: the only
thing that changes is what `bluetoothd` believes about extended advertising and
extended scanning, which is what opens `LE_InitMultipleAdvertising` and
therefore the advertising stack.

The Tahoe set (upstream's function-body patches) is kept as it was, so a build
of this kext still works on Tahoe. Both sets are tried against every page and a
set only matches the build it was cut from.

## Where the bytes come from

`tools/btd_sites.py` cuts them out of the target's own `/usr/sbin/bluetoothd`:

- it reads the x86_64 slice's `__TEXT,__text` (thin or universal Mach-O),
- finds each site by shape with the vtable slot fixed, so a different build
  cannot be patched with these bytes,
- **requires exactly one match per site** — two matches (an ambiguous binary) or
  zero (a different build) makes it refuse to write anything,
- keeps every byte it does not edit, and asserts the replacement has the same
  length,
- records the binary's SHA-256 in the generated header, so the bytes, the
  offsets and the build they came from stay together.

`core` output goes to `src/plugin/btd_patterns_sequoia.hpp`, which the Makefile
picks up automatically (`-DBROADTEK_HAVE_SEQUOIA_PATTERNS`). Without that file
the kext still builds and runs; it simply does not open the gate, and
`broadtek-btd-sets` in the IO registry shows only the Tahoe set.

The workflow `.github/workflows/patterns.yml` does the same thing on a
`macos-15-intel` runner, which is a way to obtain a set from a real install
without a tester's machine. **A set is only guaranteed for the build it was cut
from**, so a tester should still run `tools/dump-macos-bluetoothd.sh` on their
own Mac and compare the digest printed by `make patterns`.

## Page re-validation, and why it is handled here

`bluetoothd` is a signed binary. The patches are written into its pages as the
kernel validates them (`_cs_validate_page`), which is also how `BlueToolFixup`
patches it. If a patched page is validated a **second** time — which happens
when macOS drops and re-reads a page — the signature check sees bytes that are
not in the file and `bluetoothd` is killed with *Code Signature Invalid*.

This fork therefore remembers every page it patched, by file offset:

1. before the real validation runs, the original bytes are put back (only for
   offsets this hook recorded, so a coincidence elsewhere cannot corrupt code);
2. the real validation then sees a pristine page;
3. the patches are applied again.

`broadtek-btd-pages-restored` counts the restores, so the mechanism is visible
in the IO registry instead of being an invisible assumption.

Interaction to be aware of: `BlueToolFixup` patches the same binary through the
same hook. This fork restores only its own bytes, so a page that both plugins
touched is validated with `BlueToolFixup`'s edits still in place. If
`bluetoothd` is ever killed with a code-signing error while both are loaded,
that is the place to look first; the workaround is upstream's
(`-broadtekadvoff` disables this kext's page patch entirely, and its HCI half
keeps working).

## The set that ships

`src/plugin/btd_patterns_sequoia.hpp` is not hand-written. It was cut by
`tools/btd_sites.py` from **this test machine's own** `/usr/sbin/bluetoothd`,
macOS 15.8.3 (24H241), x86_64 slice of the universal binary:

```
ext-adv   __text+0x3a4b93  slot 0x7c0   84c00f8438010000e8104cf9ff488b084889c7ff91c00700004189c6
ext-scan  __text+0x3a48e9  slot 0x848   84c00f8438010000e8ba4ef9ff488b084889c7ff91480800004189c6
digest    e87fe2547b9955157af6c09417876527b067bb9bb9ea987d15a07d9b1ee1ecbc
```

Both windows were proved unique in `__TEXT,__text`, each also unique with the
call displacement masked, and they do not overlap. Only those four bytes are
masked, because that is the byte run that moves between builds of the family
(a 15.7.9 build sends `c0 4c f9 ff` where this 15.8.3 sends `10 4c f9 ff` at
the advertising site, and `6a 4f f9 ff` against `ba 4e f9 ff` at the scanning
one — everything else in the 28-byte window is identical). The kext keeps
whatever the page holds in those four bytes, so the patch is not tied to one
point release.

An earlier revision of the set had been cut the same way from a macOS 15.7.9
(24G830) CI runner binary. The 15.8.3 binary above replaced it, so the set now
carries the digest of the machine it runs on.

Reproduce it:

```sh
sh tools/dump-macos-bluetoothd.sh                       # on the Mac
python3 tools/btd_sites.py <dump>/bluetoothd.x86_64 \
    --os "Sequoia 15.8.3" --build 24H241 --check-only
```

The same reasoning is cross-checked against the published Sequoia findings of
`BTLEAdvFixup` (retropineaple/ForbiddenItlwm) for the same five sites; the bytes
here are not copied from it — the tool derived them from the binary, and the
header records which binary. The header is meant to be regenerated, not edited.

## What the test machine's dump showed (2026-12-03)

- `sw_vers`: 15.8.3, build 24H241; `uname`: i386 (x86_64), Darwin 24.6.0.
- `/usr/sbin/bluetoothd` is a **universal** binary; the tool takes the x86_64
  slice, so `lipo -thin` failing on the Mac (no Xcode command line tools
  installed) does not matter.
- Both sites found once each in that binary — the values in the header above.
- `ioreg`/`ifconfig`: `awdl0` is **UP, RUNNING, MTU 1484**, with
  `IO80211VirtualInterfaceRole = AirLink`, published by AirPort_RTW88 2.0.1 on
  the RTL8821CE. Wi-Fi itself is on channel 1, country `ID`.
- Before the kext: `bluetoothd` logs `LeBroadcaster.mm::stackDidStart() --
  status != OI_OK -- status = 0x0098` and floods `Stack is not ready, cannot
  send BD_VSC_...`. That 0x98 is the gate this kext opens, so the machine has
  its own "before" line to compare the "after" against.

## What was verified, and what was not

Verified in this repository:

- the kext compiles against the macOS 15 SDK with `-Wall -Werror` and links as
  an x86_64 kext bundle (CI, `macos-15`);
- the userspace core, the `config.plist` editor and the pattern cutter pass
  their tests, including the cutter's refusal cases;
- the cutter produces the expected 28-byte windows and same-length replacements
  when run against a synthetic Mach-O that carries the same instruction shapes,
  and refuses duplicate, missing and masked-ambiguous sites;
- the cutter finds both sites in a real Apple x86_64 `bluetoothd` (macOS 15.7.9,
  24G830) and proves each 28-byte window unique, masked window included;
- the kext links the generated set and builds as a kext bundle (CI);
- the wildcard engine applies, restores and re-applies a site correctly, keeps
  the masked displacement, leaves near-misses alone, and does not touch a window
  that would cross a page boundary (userspace tests, ASan).

Not yet verified on hardware at the time of writing:

- that the cut set matches this machine's own `bluetoothd` — that is what the
  dump script is for; compare `broadtek-btd-set` (which set matched) with
  `broadtek-btd-pages-patched` (how many patches landed, expected 2);
- `stackDidStart` reporting `OI_OK` and advertising starting;
- AirDrop end to end, which additionally needs `awdl0` from the Wi-Fi driver
  (see the README's "What this does not do").
