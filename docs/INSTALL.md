# Install, and roll back, on this machine

Test machine: Dell Inspiron 15 3511, i3-1115G4, macOS Sequoia 15.8.3 (24H241),
x86_64, OpenCore. Wi-Fi RTL8821CE (`10EC:C821`) on
[AirPort_RTW88](https://github.com/xnoah222/Airport_RTW88) 2.0.1 with the legacy
stack; Bluetooth Realtek `0BDA:C829` on `RealtekBluetoothFirmware` 1.0.2 +
`BlueToolFixup` 2.7.2, alive thanks to BlueToolFixup being **before**
RealtekBluetoothFirmware in `Kernel → Add` plus two NVRAM keys.

Follow the practice this project already uses: **experiment on the USB stick,
copy to the internal ESP only after it is proven.**

## 1. Before anything: record the current state

```sh
# in macOS, or from Linux with sudo
ls /Volumes/shared/                      # the exFAT volume both OSes see
ifconfig awdl0 2>&1                      # does the Wi-Fi side have AWDL at all?
ioreg -l | grep -i bluetoothd            # nothing from BroadTek yet: it is not installed
log show --last 5m --info --predicate 'process == "bluetoothd"' | grep -iE 'stack is not|advertis' | head
```

Keep that last output: it is the "before" that the after is compared with.

## 2. Put the kext in the EFI

Either run the repository's installer from macOS:

```sh
sudo efi/install.sh --stage advaddr        # kext after Lilu, boot-args set
```

or by hand: copy `BroadTek.kext` into `EFI/OC/Kexts/` and add it to
`Kernel → Add` **immediately after Lilu**, `Enabled = true`, with
`ExecutablePath = Contents/MacOS/BroadTek` and `PlistPath = Contents/Info.plist`.

`BroadTek.kext`'s only hard dependency is Lilu, and its `OSBundleLibraries`
match what is already in the EFI, so `config.plist` needs no other change.

`BlueToolFixup` may stay where it is. Both plugins patch `bluetoothd`'s pages
through the same kernel function; Lilu chains them, and this kext restores only
the bytes it wrote itself (see [SEQUOIA.md](SEQUOIA.md) for what to do if
`bluetoothd` is ever killed with a code-signing error).

## 3. Boot and check that it loaded

```sh
ioreg -l | grep -E 'broadtek-(started|build|btd-sets|btd-set|btd-pages|adv-addr|rewriting)'
```

What to expect:

| property | meaning |
|---|---|
| `broadtek-started = Yes` | the plugin ran |
| `broadtek-build = <commit>` | which build is loaded (a kext copied from the wrong folder looks identical otherwise) |
| `broadtek-btd-sets` | the bluetoothd builds this binary can patch |
| `broadtek-btd-set` | which set actually matched, e.g. `Sequoia 15.8.3 (24H241)` |
| `broadtek-btd-pages-patched` | patches written; **2** means the branch + capability call landed |
| `broadtek-btd-pages-restored` | pages put back for a second signature check; 0 is normal until a page is re-read |
| `broadtek-adv-addr = Yes` | the advertising-set address stage is on |
| `broadtek-rewriting = off` | expected: AirDrop does not need the HCI rewriting stage |

If `broadtek-btd-sets` does not contain your macOS build, stop here: the gate is
a per-build byte patch, and this binary does not have your build. Cut one:

```sh
sh tools/dump-macos-bluetoothd.sh
make patterns BTD=/Volumes/shared/broadtek-dump/bluetoothd.x86_64 \
              BTDOS="Sequoia 15.8.3" BTDBUILD=24H241
make kext          # needs macOS + Xcode command line tools
```

then replace the kext in the EFI and boot again.

## 4. Check the gate

```sh
sudo pkill bluetoothd; sleep 8
log show --last 2m --info --predicate 'process == "bluetoothd"' | \
    grep -E 'LeBroadcaster|Stack is not|Started advertising|advertising set'
```

- **Pass:** no more `Stack is not ready`; `stackDidStart` reports `OI_OK`;
  `Server.LE.Advertise` reports advertising started for `com.apple.sharingd`.
- **Also check:** `ioreg -l | grep broadtek-adv-injected` — a non-zero,
  slowly rising count means the `0x2035` commands are going out (one per
  advertising set, every time a set is enabled).
- **Regression check:** AirPods, keyboard and mouse still connect.

## 5. AirDrop

1. Same Apple ID (or "Everyone" in AirDrop's settings) on the iPhone and the Mac.
2. iPhone: share sheet → AirDrop. The Mac should appear.
3. Watch `awdl0` on the Mac during the attempt:

   ```sh
   ifconfig awdl0 | head -3
   ```

   On this machine `awdl0` depends on AirPort_RTW88, whose AWDL code is
   experimental in 2.0.1. **If `awdl0` is absent or down, a working Bluetooth
   half is not enough**: the Mac may be listed and the transfer will still fail.
   That is a Wi-Fi driver limitation, not this kext's — report it as such.

## Rollback

Any of these, in order of least damage:

```sh
sudo efi/uninstall.sh            # switches the entry off, removes the boot-args
```

- or set `Kernel → Add` entry for BroadTek to `Enabled = false`;
- or remove `BroadTek.kext` from `EFI/OC/Kexts/`;
- or boot with `-broadtekoff`, which makes the plugin do nothing at all;
- or boot with `-broadtekadvoff`, which leaves the HCI path alone and only skips
  the `bluetoothd` patch (useful to tell the two halves apart).

Nothing BroadTek does is written to disk: the `bluetoothd` patch lives in
memory only, and a boot without the kext (or with `-broadtekoff`) is a clean
machine.

## Telling the two halves apart

| symptom | likely half |
|---|---|
| `bluetoothd` still says "Stack is not ready" | the gate: no pattern set matched (check `broadtek-btd-set`) |
| advertising starts, `broadtek-adv-injected` stays 0 | the HCI path: check `-broadtekoff`/`-broadtekadvaddroff` and that `IOUSBHostPipe` hooks landed (`broadtek-hooks`) |
| advertising starts, iPhone never lists the Mac | the iPhone's own side: same Apple ID, AirDrop visibility, Wi-Fi/BT on, and the announcement copy |
| iPhone lists the Mac, transfer fails | AWDL: `awdl0`, channels 149/44, the Wi-Fi driver |