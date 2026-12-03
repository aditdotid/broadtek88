#!/bin/sh
# Is BroadTek really going to be loaded at boot? Works from Fedora or macOS.
#
#   sudo sh cek-esp-broadtek.sh          # diagnose only (read-only)
#   sudo sh cek-esp-broadtek.sh --fix    # copy the kext and add the entry
#
# "The kext is in the ESP" and "the kext is in the ESP's config.plist" are two
# different things, and the second one is what OpenCore injects. A kext that is
# present but not listed (or listed as Enabled=false, or before Lilu) gives
# exactly the symptom this project hit: kextstat has no BroadTek, the kernel log
# says nothing about it, and bluetoothd keeps printing "Stack is not ready".

set -u

FIX=0
[ "${1:-}" = "--fix" ] && FIX=1
STAGE=${STAGE:-advaddr}
say() { printf '%s\n' "$*"; }

# ---------------------------------------------------------------- find the ESP
# ESP=/some/mount can be given to point at a specific volume (a USB ESP, or a
# rehearsal copy); otherwise it is found by what it contains.
ESP=${ESP:-}
if [ "$(uname -s)" = "Darwin" ]; then
    ROOTPART=$(diskutil info / 2>/dev/null | awk -F: '/Part of Whole/ {gsub(/ /,"",$2); print $2}')
    ESPPART=$(diskutil list "$ROOTPART" 2>/dev/null | awk '/EFI/ {print $NF; exit}')
    [ -n "${ESPPART:-}" ] || { say "tidak ada partisi EFI di $ROOTPART"; exit 1; }
    mount | grep -q "$ESPPART" || diskutil mount "$ESPPART" >/dev/null 2>&1
    ESP=$(mount 2>/dev/null | awk -v d="$ESPPART" '$1 ~ d {print $3; exit}')
    OSNAME="macOS ($ESPPART)"
else
    OSNAME="Linux"
    for m in ${ESP:-} $(findmnt -rno TARGET -t vfat,fat 2>/dev/null) /boot/efi /boot/EFI; do
        [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
    done
fi
[ -n "${ESP:-}" ] || { say "ESP OpenCore tidak ketemu / belum di-mount."; say "  coba: sudo mount /dev/nvme0n1p1 /boot/efi"; exit 1; }

OC="$ESP/EFI/OC"
say "== sistem: $OSNAME"
say "== ESP   : $ESP   (sisa ruang: $(df -h "$ESP" | awk 'NR==2 {print $4}'))"
say ""

say "== 1) file kext di ESP =="
if [ -d "$OC/Kexts/BroadTek.kext" ]; then
    say "  BroadTek.kext: ADA"
    say "  isi: $(find "$OC/Kexts/BroadTek.kext" -type f | wc -l) file"
    find "$OC/Kexts/BroadTek.kext" -type f | head -8 | sed 's|^|    |'
    BIN="$OC/Kexts/BroadTek.kext/Contents/MacOS/BroadTek"
    if [ -f "$BIN" ]; then
        say "  sha256 executable: $(sha256sum "$BIN" | cut -c1-16)"
        say "  arch: $(file -b "$BIN" 2>/dev/null | cut -c1-60)"
    else
        say "  TIDAK ADA Contents/MacOS/BroadTek -> OpenCore tidak bisa memuatnya"
    fi
else
    say "  BroadTek.kext: TIDAK ADA di $OC/Kexts"
fi
# AppleDouble: copying kexts through exFAT leaves ._ files that OpenCore chokes on
AD=$(find "$OC/Kexts" -maxdepth 1 -name '._*' 2>/dev/null | wc -l)
say "  file '._*' di Kexts: $AD $([ "$AD" -gt 0 ] && echo '(sebaiknya dihapus)')"

say ""
say "== 2) entri di config.plist (yang benar-benar di-inject OpenCore) =="
python3 - "$OC/config.plist" <<'PY'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
adds = d.get('Kernel', {}).get('Add', [])
names = [e.get('BundlePath') for e in adds]
enabled = [e.get('BundlePath') for e in adds if e.get('Enabled')]
print("  total entri: %d, enabled: %d" % (len(adds), len(enabled)))
for i, e in enumerate(adds):
    n = e.get('BundlePath') or ''
    if 'lilu' in n.lower() or 'broadtek' in n.lower():
        print("  %2d  %-26s Enabled=%-5s Exe=%s Plist=%s" % (
            i, n, e.get('Enabled'), e.get('ExecutablePath'), e.get('PlistPath')))
li = next((i for i, n in enumerate(names) if n and 'Lilu.kext' == n), None)
bi = next((i for i, n in enumerate(names) if n and 'BroadTek.kext' == n), None)
print()
if bi is None:
    print("  VERDICT: entri BroadTek.kext TIDAK ADA -> OpenCore tidak akan meng-injectnya")
elif not adds[bi].get('Enabled'):
    print("  VERDICT: entri BroadTek.kext ada tapi Enabled=false")
elif li is not None and bi < li:
    print("  VERDICT: BroadTek sebelum Lilu -> plugin Lilu tidak akan start")
else:
    print("  VERDICT: entri ada, enabled, setelah Lilu -> OpenCore seharusnya meng-injectnya")
    print("           (kalau masih tidak termuat, lanjut ke byte 3 di bawah)")
args = d.get('NVRAM', {}).get('Add', {}).get('7C436110-AB2A-4BBB-A880-FE41995C9F82', {}).get('boot-args', '')
print("  boot-args di config: %s" % args)
print("  -broadtekdbg: %s | -broadtekoff: %s" % (
    '-broadtekdbg' in args, '-broadtekoff' in args))
PY

say ""
say "== 3) kalau entrinya sudah benar: bisa dibaca OpenCore? =="
say "  file yang isinya tidak masuk akal di EFi/OC sering bikin OpenCore berhenti"
say "  memuat sisa daftar. Cek Info.plist kext:"
if [ -f "$OC/Kexts/BroadTek.kext/Contents/Info.plist" ]; then
    python3 - "$OC/Kexts/BroadTek.kext/Contents/Info.plist" <<'PY' | sed 's/^/    /'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
for k in ('CFBundleIdentifier', 'CFBundleExecutable', 'CFBundleVersion', 'CFBundlePackageType'):
    print("%s = %s" % (k, d.get(k)))
print("OSBundleLibraries = %s" % (d.get('OSBundleLibraries') or {}))
PY
else
    say "    Info.plist tidak ada"
fi

if [ "$FIX" -eq 0 ]; then
    say ""
    say "Hanya membaca. Untuk memperbaiki:  sudo sh $0 --fix"
    exit 0
fi

# ------------------------------------------------------------------- the fix
say ""
say "== 4) perbaikan =="
SRC=${SRC:-}
if [ -z "${SRC:-}" ]; then
    for c in /Volumes/shared/broadtek88/BroadTek-1.0.0/BroadTek.kext \
             /run/media/ditzz/shared/broadtek88/BroadTek-1.0.0/BroadTek.kext \
             /Volumes/shared/BroadTek-1.0.0/BroadTek.kext \
             /run/media/ditzz/shared/BroadTek-1.0.0/BroadTek.kext; do
        [ -d "$c" ] && { SRC="$c"; break; }
    done
fi
[ -n "${SRC:-}" ] && [ -d "$SRC" ] || { say "  BroadTek.kext sumber tidak ketemu; unzip dulu: cd /run/media/ditzz/shared/broadtek88 && unzip -o BroadTek-1.0.0.zip"; exit 1; }

CONFIGURE=${CONFIGURE:-}
[ -n "$CONFIGURE" ] || for c in /Volumes/shared/broadtek88/efi/configure.py \
                                  /run/media/ditzz/shared/broadtek88/efi/configure.py; do
    [ -f "$c" ] && { CONFIGURE="$c"; break; }
done
[ -n "${CONFIGURE:-}" ] || { say "  configure.py tidak ketemu di volume shared"; exit 1; }

say "  sumber kext : $SRC"
say "  configure.py: $CONFIGURE"

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
python3 "$CONFIGURE" install "$OC/config.plist" "$TMP" "$STAGE" || { say "  configure.py gagal"; exit 1; }
python3 -c "import plistlib,sys; plistlib.load(open(sys.argv[1],'rb'))" "$TMP" || { say "  config baru tidak valid"; exit 1; }

BK="$OC/config.plist.pre-broadtek-$(date +%Y%m%d-%H%M%S)"
cp "$OC/config.plist" "$BK" && say "  cadangan: $BK"
rm -rf "$OC/Kexts/BroadTek.kext"
cp -R "$SRC" "$OC/Kexts/BroadTek.kext" || { say "  salin kext gagal (ruang ESP?)"; exit 1; }
cp "$TMP" "$OC/config.plist"
find "$OC/Kexts" -name '._*' -delete 2>/dev/null
sync

say ""
say "== 5) bukti setelah perbaikan =="
A=$(sha256sum "$SRC/Contents/MacOS/BroadTek" | cut -d' ' -f1)
B=$(sha256sum "$OC/Kexts/BroadTek.kext/Contents/MacOS/BroadTek" 2>/dev/null | cut -d' ' -f1)
say "  kext di ESP: ${B:-TIDAK ADA}"
[ "${A:-x}" = "${B:-y}" ] && say "  -> identik dengan sumber" || say "  -> BERBEDA, jangan reboot dulu"
python3 - "$OC/config.plist" <<'PY' | sed 's/^/  /'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
names = [e.get('BundlePath') for e in d.get('Kernel', {}).get('Add', []) if e.get('Enabled')]
try:
    print("BroadTek enabled di urutan %d (Lilu di %d)" % (names.index('BroadTek.kext'), names.index('Lilu.kext')))
except ValueError:
    print("ENTRY MASIH TIDAK ADA")
print("boot-args:", d.get('NVRAM', {}).get('Add', {}).get('7C436110-AB2A-4BBB-A880-FE41995C9F82', {}).get('boot-args', ''))
PY
say ""
say "Selesai. Reboot, lalu:"
say "  kextstat | grep -i broadtek"
say "  ioreg -l | grep broadtek-"