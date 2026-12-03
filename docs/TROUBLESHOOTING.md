# When it half-works

The Bluetooth half (this kext) and the AWDL half (the Wi-Fi driver) fail in
different ways, and AirDrop has two directions that can differ. This page is
what to check first, in order, and what evidence to keep.

Run `sh tools/airdrop-probe.sh --watch 90` on the Mac (sudo if `watch.log` comes
out empty), then do the attempt from the iPhone while it watches. Everything it
prints also lands in `/Volumes/shared/broadtek-airdrop/`.

## The iPhone does not list the Mac

The Mac seeing the iPhone only proves the Mac's *browse* works. For the iPhone's
share sheet to list the Mac, the Mac has to be discoverable, and that is decided
on the Mac:

1. **Receiving setting.** Finder → AirDrop → *Allow me to be discovered by*.
   `Contacts Only` (the default) hides the Mac from any device whose Apple ID is
   not in the Mac's contacts, while still letting the Mac see others. Set
   `Everyone` for a test; the probe prints the current value
   (`defaults read com.apple.sharingd DiscoverableMode`).
2. **The AirDrop window open.** macOS advertises more reliably while the AirDrop
   window is open. Keep it open during the attempt.
3. **The iPhone's cache.** iOS remembers peers; if the Mac was once listed as
   unavailable, toggle AirDrop on the iPhone (or Wi-Fi) and try again.
4. **Same Apple ID, or Everyone on both sides.** A mismatch looks like "the
   other device never appears".
5. Only then suspect the kext: `broadtek-btd-pages-patched` should be 2 and
   `broadtek-adv-injected` should move. If the gate never opened, `bluetoothd`
   still logs `Stack is not ready`, and the Mac is not advertising at all.

## The Mac lists the iPhone but the iPhone never lists the Mac, and the gate is open

Then the BLE advertisement is going out and the iPhone is not acting on it. The
things this project can see:

- **`broadtek-adv-injected`** counts the `0x2035` commands sent. The controller
  does not report whether it accepted them, and an advertising set with a zero
  address is ignored by iOS (the failure mode `BTLEAdvFixup` calls #102). A
  counter that rises while the iPhone still sees nothing points at the address
  or at the advertisement's contents, not at the gate.
- **Which set matched** (`broadtek-btd-set`). A wrong build's bytes would not
  match at all, so a match means the gate is really open.

## OpenCore says `Prelinked injection BroadTek.kext (...) - Invalid Parameter`

The kext is in the ESP, the entry is enabled and after Lilu, the file reads back
with the same SHA-256 as the release — and `kextstat` still has no BroadTek, the
kernel log mentions it nowhere, and `bluetoothd` keeps saying "Stack is not
ready". That combination has one usual cause: **the kext links with one of its
own symbols undefined**. A kext link tolerates undefined symbols (that is how
`_lilu` waits for Lilu), so a translation unit left out of the build, or a C
function declared without `extern "C"` in a C++ caller, produces a kext that
builds, ships and installs perfectly, and that OpenCore refuses at boot. It says
so in its own log (enable file logging with `cek-oc-inject.sh --debug-log`):

```
OC: Prelinked injection BroadTek.kext (Bluetooth: software LL Privacy (BroadTek)) - Invalid Parameter
```

Catch it before shipping:

```sh
python3 tools/check-undefined.py build/out/BroadTek.kext/Contents/MacOS/BroadTek
```

It fails when an undefined symbol belongs to this project (`bt_`, `BroadTek`,
`kern_`, or a mangled name that demangles to one), and `make kext` runs it.

Two things that look like causes and are not:

- **Loading the kext by hand** (`kmutil load -p`, `uji-muat-broadtek.sh`) fails
  with `Failed to bind '_lilu' as could not find a kext with 'as.vit9696.Lilu'
  bundle-id`, because kmutil skips adding the already-loaded Lilu to the new
  collection. A Lilu plugin cannot be loaded that way, and this says nothing
  about the kext.
- **Ownership on the ESP**: every file on a FAT ESP reads as `99:99`, and
  kernelmanagerd refuses a kext that is not owned by `0:0`
  (`Invalid ownership (99:99) should be (0:0)`). OpenCore reads the FAT
  directly, so this only affects hand-loading; the test copies the bundle to
  `/tmp` and chowns it for that reason.

## Transfers are slow

AirDrop moves data over AWDL, not over the infrastructure Wi-Fi link, so the
speed is the AWDL radio's, on the channel the driver can give it.

- On this machine the Wi-Fi sits on **2.4 GHz, channel 1, 20 MHz**. AWDL is
  designed around 5 GHz (typically 149/44/6, 80 MHz); a 1×1 card on 2.4 GHz
  20 MHz has a ceiling in the low tens of Mbit/s, and this driver's AWDL is
  experimental on top of that.
- **Test:** connect the Mac to a 5 GHz network (or any 5 GHz AP) and repeat the
  transfer. If speed follows the channel, the radio is the limit, not the kext.
- **Measure instead of guessing:** the probe samples `netstat -ibn -I awdl0`
  before and after the watch window; the byte difference over that time is the
  throughput. `watch-filtered.log` shows whether AWDL actually came up
  (`awdl`/`AirDrop` lines from `sharingd`).
- Both directions use the same radio, so "slow Mac → iPhone" and "iPhone cannot
  see the Mac" are not the same fault: the first is throughput, the second is
  discovery.

## What to send back

```
ioreg -l | grep broadtek- > /Volumes/shared/broadtek-after-ioreg.txt
log show --last 10m --info --predicate 'process == "bluetoothd"' > /Volumes/shared/broadtek-after-btd.log
/Volumes/shared/broadtek-airdrop/probe.txt
/Volumes/shared/broadtek-airdrop/watch-filtered.log
```

That is enough to tell the three cases apart: gate closed, gate open but advert
not acted on, or advert fine and the radio slow.