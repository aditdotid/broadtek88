![BroadTek: Broadcom behaviour on a Realtek Bluetooth controller](docs/upstream/banner.png)

**English** | [Bahasa Indonesia](README.id.md)

<p align="center">
  <img alt="macOS Sequoia 15" src="https://img.shields.io/badge/macOS-Sequoia%2015.8-0B0D12?logo=apple&logoColor=white">
  <img alt="Bluetooth LE" src="https://img.shields.io/badge/Bluetooth-LE%20HCI-1F6FEB?logo=bluetooth&logoColor=white">
  <img alt="Lilu plugin" src="https://img.shields.io/badge/Lilu-plugin-7C5CFF">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-blue">
</p>

# BroadTek — Sequoia backport for Realtek combo cards

**Broadcom behaviour on a Realtek Bluetooth controller.** A Lilu plugin that
lets macOS start Bluetooth LE advertising — the thing every Continuity feature
is built on — on a controller macOS otherwise classifies as a third-party
dongle, so an iPhone can list the Mac for **AirDrop** and **Handoff**.

This is a fork of [FranciumOS-org/BroadTek](https://github.com/FranciumOS-org/BroadTek)
0.3.0 (MIT), backported from macOS Tahoe 26 to **macOS Sequoia 15.8.3** and
extended for the **RTL8821CE combo** (`10EC:C821` Wi-Fi, `0BDA:C829` Bluetooth)
of this project's test machine, a Dell Inspiron 15 3511 hackintosh.

*Read this before installing: the Bluetooth half is necessary for AirDrop but
not sufficient on its own. AirDrop also needs AWDL from the Wi-Fi driver — see
[What this does not do](#what-this-does-not-do).*

## What it does

macOS `bluetoothd` decides what a Bluetooth controller can do from its own
chipset classification, not from what the controller reports. A USB controller
that is not Apple's is classified `THIRD_PARTY_DONGLE` (chipset 0), and for that
chipset:

1. `bluetoothd` refuses every Continuity advertisement with *"Stack is not
   ready"*, because the LE advertising stack never starts
   (`LE_InitMultipleAdvertising` fails with `0x98`). The gate is two capability
   queries answered from the chipset number: extended advertising and extended
   scanning.
2. Every advertising set is created with a random own address, but `bluetoothd`
   only sends the legacy *LE Set Random Address* (`0x2005`), never *LE Set
   Advertising Set Random Address* (`0x2035`), so the sets go out with no
   address an iPhone could match.

BroadTek fixes both:

- **The gate:** it patches `bluetoothd` in memory as each code page is
  validated, so the two capability queries answer "supported" and the stack
  starts. The patch bytes are cut per `bluetoothd` build; a build with no set is
  left untouched, and reports that it was.
- **The address:** it sits on the HCI stream between `bluetoothd` and the
  controller (hooking `IOUSBHostPipe` through Lilu) and sends `0x2035` with the
  current address before each advertising set is enabled. This is the only
  command BroadTek sends itself, and the one that made the Handoff banner
  appear on the iPhone in upstream testing.

Upstream's other work — LL Privacy emulation for identity-resolving keys,
accept-list and connection translation, and the Intel-specific HCI fix-ups — is
carried over unchanged. It is off by default (`-broadtekrw` turns it on) and is
not needed for AirDrop.

## What works

| | Sequoia 15.8.3, RTL8821CE combo |
|---|---|
| Bluetooth HCI (`0BDA:C829`) | Works with `RealtekBluetoothFirmware` + `BlueToolFixup`, as before |
| LE advertising gate | Patched once a pattern set for your `bluetoothd` build is compiled in |
| Advertising-set address (`0x2035`) | Injected by the kext, independent of the build |
| AirDrop, Handoff (BT half) | Advertising starts and carries an address |
| AirDrop end-to-end | **Needs AWDL from the Wi-Fi driver** — see below |
| Existing LE accessories (AirPods, keyboards) | Unchanged |

Upstream measured AirDrop both ways and Handoff working on Tahoe with this
approach (see [docs/upstream/STATE.md](docs/upstream/STATE.md)). On Sequoia the
same sites exist, and the set shipped here was cut by `tools/btd_sites.py` from
**this machine's own** macOS 15.8.3 (24H241) `/usr/sbin/bluetoothd`
(SHA-256 `e87fe254…`): both sites found once each, only the 4-byte call
displacement masked, so it also covers the rest of the 15.8.x family. The
evidence and the reproduction command are in [docs/SEQUOIA.md](docs/SEQUOIA.md).

## What this does not do

**AirDrop also needs AWDL from the Wi-Fi driver.** AirDrop discovers and
transfers over Apple Wireless Direct Link; Bluetooth only carries the
advertisement that makes the Mac appear. On this machine Wi-Fi is a RTL8821CE
driven by [AirPort_RTW88](https://github.com/xnoah222/Airport_RTW88) 2.0.1,
whose AWDL/P2P code is present but experimental and not a supported feature of
that release. On this machine `awdl0` does come up (`IO80211VirtualInterfaceRole
= AirLink`), so the interface is not the blocker any more — whether it can
actually sync and carry a transfer is what an AirDrop attempt will show. Watch
it while trying:

```sh
ifconfig awdl0            # this machine: UP, RUNNING, role AirLink
```

This kext does not patch, drive or fake AWDL. If `awdl0` is absent or idle
during the attempt, the Wi-Fi side is the blocker, not this kext.

It also does not:

- make the controller Apple's (the chipset stays 0, so Apple's own vendor
  commands and firmware updates are still not used);
- unlock with an Apple Watch on Realtek (upstream: the Watch link stalls);
- work on macOS builds it has no pattern set for — it leaves them alone rather
  than guessing.

## Requirements

- macOS Sequoia 15.8.x (built against 15.8.3 / 24H241), x86_64.
- [Lilu](https://github.com/acidanthera/Lilu) ≥ 1.6.0, loaded **before**
  BroadTek.
- A Bluetooth controller macOS treats as a USB dongle (Realtek combo, Intel or
  any USB HCI controller) whose firmware and BlueToolFixup already work.
- AMFI relaxed the way any `bluetoothd` patcher needs it
  (`amfi_get_out_of_my_way=0x1`, or AMFIPass). Without it the HCI half still
  runs; the gate patch does not.

## Install

1. Put `BroadTek.kext` in `EFI/OC/Kexts/` and add it to `Kernel → Add` **after**
   Lilu. `efi/install.sh` does that and sets the boot-args.
2. Boot, then confirm it is loaded:

   ```sh
   ioreg -l | grep -E 'broadtek-(started|build|btd-sets|btd-set|adv-addr)'
   ```

   `broadtek-btd-sets` lists the builds this binary can patch. If your macOS
   build is not in it, nothing is patched — deliberately.
3. Restart `bluetoothd` and read the gate:

   ```sh
   sudo pkill bluetoothd
   log show --last 2m --info --predicate 'process == "bluetoothd"' | \
       grep -E 'LeBroadcaster|Stack is not ready|Started advertising'
   ```

   `stackDidStart` should report `OI_OK`, and the "Stack is not ready" lines
   should stop. `broadtek-adv-injected` in `ioreg` counts the `0x2035` commands
   sent.

Full walkthrough, including the OpenCore details for this laptop and the
rollback path: [docs/INSTALL.md](docs/INSTALL.md).

## Build

Kexts need the macOS SDK, so the build runs on macOS; CI uses GitHub's
`macos-15` runner, which is Sequoia:

```sh
make test     # userspace core (ASan), config editor, pattern cutter
make kext     # build/out/BroadTek.kext
make release  # build/out/BroadTek-1.0.0.zip
```

### Cutting the `bluetoothd` pattern set for a build

The patterns are facts about one specific binary, so they are derived from it
rather than guessed. On the target Mac:

```sh
sh tools/dump-macos-bluetoothd.sh        # writes /Volumes/shared/broadtek-dump/
make patterns BTD=/path/bluetoothd.x86_64 BTDOS="Sequoia 15.8.3" BTDBUILD=24H241
make kext
```

`tools/btd_sites.py` finds the two capability call sites in the x86_64
`__TEXT,__text`, proves each window occurs exactly once, keeps every byte it
does not edit (call displacements included), and writes
`src/plugin/btd_patterns_sequoia.hpp` with the binary's SHA-256. A set that does
not match once is refused rather than written. The test suite exercises the tool
against a synthetic Mach-O, including the cases it must reject (duplicate site,
missing site, near-misses).

## Repository layout

| | |
|---|---|
| `src/core/` | freestanding HCI and resolving-list code, no kernel dependencies |
| `src/plugin/` | the Lilu plugin: USB hooks, HCI rewriting, `bluetoothd` page hook |
| `src/plugin/kern_btdpatches.hpp` | per-build `bluetoothd` patch sets |
| `tools/btd_sites.py` | cuts and proves the patterns |
| `tools/dump-macos-bluetoothd.sh` | collects what pattern cutting needs, on the Mac |
| `efi/` | OpenCore install/uninstall for the kext and its boot-args |
| `dist/` | Apple Watch helper installer (upstream feature, not needed for AirDrop) |
| `docs/SEQUOIA.md` | what the backport changed, and what to verify |
| `docs/INSTALL.md` | install and rollback on this laptop |
| `docs/upstream/` | upstream design and reverse-engineering notes, kept verbatim |

## Credits and licence

MIT (see [LICENSE](LICENSE)). Derived from
[FranciumOS-org/BroadTek](https://github.com/FranciumOS-org/BroadTek) by
FranciumOS (MIT). The page-validation technique follows the approach used by
`BlueToolFixup` (acidanthera/BrcmPatchRAM, GPL-3.0) and the HCI hooks follow
`IntelBTPatcher` (OpenIntelWireless/IntelBluetoothFirmware, GPL-3.0); no code
from those projects is copied here. The Bluetooth half of `bluetoothd` was
traced independently; [retropineaple/ForbiddenItlwm](https://github.com/retropineaple/ForbiddenItlwm)'s
`BTLEAdvFixup` is cited as prior art for the same sites, and its Sequoia
findings were used to check that they exist — the bytes in this repository are
derived from the target's binary by `tools/btd_sites.py`.