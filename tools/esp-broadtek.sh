#!/bin/sh
# Put BroadTek into the ESP this Mac actually boots from, with proof.
#
#   sudo sh /Volumes/shared/esp-broadtek.sh          # diagnose only
#   sudo sh /Volumes/shared/esp-broadtek.sh --fix    # diagnose, then install
#
# Why this exists: boot-args live in NVRAM and survive an EFI switch, so a Mac
# can show -broadtekdbg/-broadtekadvaddr in `nvram boot-args` while the ESP it
# booted never got the kext or the Kernel -> Add entry. kextstat then shows no
# BroadTek and bluetoothd keeps saying "Stack is not ready", exactly like the
# kext being broken. This script looks at the ESP of the disk macOS boots from,
# not at NVRAM.

set -u

FIX=0
[ "${1:-}" = "--fix" ] && FIX=1

CONFIGURE=/Volumes/shared/broadtek88/efi/configure.py
STAGE=${STAGE:-advaddr}
say() { printf '%s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

say "== 0) lingkungan =="
sw_vers | sed 's/^/  /'
say "  nvram boot-args: $(nvram boot-args 2>/dev/null | cut -f2- || echo '(none)')"
say "  (boot-args hidup di NVRAM, jadi ini BUKAN bukti ESP-nya berisi kext)"
say ""

say "== 1) disk macOS yang sedang dipakai =="
# The ESP keeps the label it came with ("NO NAME" on this machine), so a mounted
# volume is recognised by its contents, not by its name.
for m in /Volumes/*; do
    [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
done
ROOTPART=$(diskutil info / 2>/dev/null | awk -F: '/Part of Whole/ {gsub(/ /,"",$2); print $2}')
[ -n "${ROOTPART:-}" ] || { say "  tidak bisa menentukan disk root"; exit 1; }
say "  root ada di: $ROOTPART"
ESPPART=$(diskutil list "$ROOTPART" 2>/dev/null | awk '/EFI/ {print $NF; exit}')
[ -n "${ESPPART:-}" ] || { say "tidak ada partisi EFI di $ROOTPART"; exit 1; }
say "  ESP-nya: $ESPPART$([ -n "$ESP" ] && echo " (sudah ter-mount di $ESP)")"

say ""
say "== 2) mount ESP itu =="
if [ -n "${ESP:-}" ]; then
    say "  sudah ter-mount di: $ESP"
elif ! mount | grep -q "$ESPPART"; then
    diskutil mount "$ESPPART" 2>&1 | sed 's/^/  /'
fi
M=${ESP:-$(mount 2>/dev/null | awk -v d="$ESPPART" '$1 ~ d {print $3; exit}')}
if [ -z "${M:-}" ]; then
    say "  GAGAL mount $ESPPART. Coba manual:  sudo diskutil mount $ESPPART"
    say "  lalu jalankan lagi skrip ini."
    exit 1
fi
say "  ter-mount di: $M"

OC="$M/EFI/OC"
say ""
say "== 3) isi ESP yang benar-benar di-boot =="
if [ ! -f "$OC/config.plist" ]; then
    say "  TIDAK ADA $OC/config.plist -> ESP ini bukan ESP OpenCore, atau"
    say "  OpenCore-nya ada di lokasi lain. Isi $M/EFI:"
    ls -la "$M/EFI" 2>/dev/null | sed 's/^/    /'
    exit 1
fi
say "  kext di $OC/Kexts yang menyebut BroadTek:"
ls -d "$OC"/Kexts/*BroadTek* 2>/dev/null | sed 's/^/    /' || say "    (tidak ada)"
if [ -f "$OC/Kexts/BroadTek.kext/Contents/MacOS/BroadTek" ]; then
    say "    sha256: $(shasum -a 256 "$OC/Kexts/BroadTek.kext/Contents/MacOS/BroadTek" | cut -c1-16)"
fi
say ""
say "  entri Kernel -> Add (urut, setelah Lilu yang penting):"
python3 - "$OC/config.plist" <<'PY' | sed 's/^/    /'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
adds = d.get('Kernel', {}).get('Add', [])
names = [(e.get('BundlePath'), bool(e.get('Enabled'))) for e in adds]
print("total %d entri" % len(names))
for i, (n, en) in enumerate(names):
    if 'lilu' in (n or '').lower() or 'broadtek' in (n or '').lower():
        print("%2d  %-28s enabled=%s" % (i, n, en))
args = d.get('NVRAM', {}).get('Add', {}).get('7C436110-AB2A-4BBB-A880-FE41995C9F82', {}).get('boot-args')
print("boot-args di config:", args)
PY

say ""
say "== 4) status di kernel sekarang =="
kmutil showloaded --list-only 2>/dev/null | grep -iE 'lilu|broadtek' | sed 's/^/  /' || say "  (tidak ada Lilu/BroadTek)"
say "  (BroadTek tidak muncul di sini = tidak di-inject saat boot)"

if [ "$FIX" -eq 0 ]; then
    say ""
    say "Diagnosa saja. Untuk memasang ke ESP ini:  sudo sh $0 --fix"
    exit 0
fi

say ""
say "== 5) pasang ke ESP ini =="
SRC=${SRC:-}
if [ -z "${SRC:-}" ]; then
    for c in /Volumes/shared/broadtek88/BroadTek-1.0.0/BroadTek.kext \
             /Volumes/shared/BroadTek-1.0.0/BroadTek.kext \
             /Volumes/shared/broadtek88/BroadTek.kext; do
        [ -d "$c" ] && { SRC="$c"; break; }
    done
fi
if [ -z "${SRC:-}" ] || [ ! -d "$SRC" ]; then
    say "  BroadTek.kext tidak ketemu. Unzip dulu:"
    say "    cd /Volumes/shared/broadtek88 && unzip -o BroadTek-1.0.0.zip"
    exit 1
fi
say "  sumber: $SRC"
say "  sha256 sumber: $(shasum -a 256 "$SRC/Contents/MacOS/BroadTek" | cut -c1-16)"

[ -d "$OC/Kexts/Lilu.kext" ] || { say "  Lilu.kext tidak ada di $OC/Kexts; plugin Lilu tidak akan jalan."; exit 1; }

if [ ! -f "$CONFIGURE" ]; then
    say "  $CONFIGURE tidak ada; salin dulu dari repo:"
    say "    cp <repo>/efi/configure.py /Volumes/shared/broadtek88/efi/"
    exit 1
fi

TMP=$(mktemp -t config.plist)
trap 'rm -f "$TMP"' EXIT
python3 "$CONFIGURE" install "$OC/config.plist" "$TMP" "$STAGE" || { say "  configure.py gagal"; exit 1; }
plutil -lint "$TMP" >/dev/null || { say "  config baru tidak valid; tidak ada yang diubah"; exit 1; }

BK="$OC/config.plist.pre-broadtek-$(date +%Y%m%d-%H%M%S)"
cp "$OC/config.plist" "$BK" && say "  cadangan config: $BK"

rm -rf "$OC/Kexts/BroadTek.kext"
ditto "$SRC" "$OC/Kexts/BroadTek.kext" || { say "  salin kext gagal (ruang ESP?)"; exit 1; }
cp "$TMP" "$OC/config.plist"
find "$OC/Kexts" -name '._*' -delete 2>/dev/null || true
sync

say ""
say "== 6) bukti setelah pemasangan =="
A=$(shasum -a 256 "$SRC/Contents/MacOS/BroadTek" | cut -d' ' -f1)
B=$(shasum -a 256 "$OC/Kexts/BroadTek.kext/Contents/MacOS/BroadTek" 2>/dev/null | cut -d' ' -f1)
say "  kext di ESP: ${B:-TIDAK ADA}"
[ "${A:-x}" = "${B:-y}" ] && say "  -> identik dengan sumber" || say "  -> BERBEDA, jangan reboot dulu"
python3 - "$OC/config.plist" <<'PY' | sed 's/^/  /'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
names = [e.get('BundlePath') for e in d.get('Kernel', {}).get('Add', []) if e.get('Enabled')]
try:
    i = names.index('BroadTek.kext')
    print("entry enabled di urutan %d (Lilu di %d)" % (i, names.index('Lilu.kext')))
except ValueError:
    print("ENTRY TIDAK ADA")
args = d.get('NVRAM', {}).get('Add', {}).get('7C436110-AB2A-4BBB-A880-FE41995C9F82', {}).get('boot-args', '')
print("boot-args:", args)
PY

say ""
say "Selesai. Reboot, lalu:"
say "  ioreg -l | grep broadtek- | head"
say "  kextstat | grep -i broadtek"