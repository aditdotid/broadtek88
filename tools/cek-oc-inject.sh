#!/bin/sh
# Why does OpenCore not inject a kext whose entry looks perfect?
#
#   sudo sh cek-oc-inject.sh              # inspect (read-only)
#   sudo sh cek-oc-inject.sh --debug-log  # also turn OpenCore's file log on
#
# What this answers, beyond cek-esp-broadtek.sh:
#   * which EFI file the firmware actually booted (BootCurrent / boot-path)
#   * Kernel -> Block and Kernel -> Force, which override a perfect Add entry
#   * OpenCore's version, and whether debug logging is already on
#   * the BroadTek lines of any existing OpenCore log
# With --debug-log it sets Misc -> Debug -> Target to write a log file next to
# config.plist (backup kept), so the next boot says exactly what happened to
# BroadTek.kext.

set -u
DEBUGLOG=0
[ "${1:-}" = "--debug-log" ] && DEBUGLOG=1
say() { printf '%s\n' "$*"; }

OS=$(uname -s)
if [ "$OS" = "Darwin" ]; then
    # by contents first: the ESP's label is whatever it is ("NO NAME" here)
    ESP=
    for m in /Volumes/*; do
        [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
    done
    if [ -z "$ESP" ]; then
        RP=$(diskutil info / 2>/dev/null | awk -F: '/Part of Whole/ {gsub(/ /,"",$2); print $2}')
        EP=$(diskutil list "$RP" 2>/dev/null | awk '/EFI/ {print $NF; exit}')
        if [ -n "${EP:-}" ]; then
            diskutil mount "$EP" >/dev/null 2>&1 || true
            for m in /Volumes/*; do
                [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
            done
        fi
    fi
else
    ESP=
    for m in $(findmnt -rno TARGET -t vfat,fat 2>/dev/null) /boot/efi; do
        [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
    done
fi
[ -n "${ESP:-}" ] || { say "ESP OpenCore tidak ketemu / belum di-mount"; exit 1; }
OC="$ESP/EFI/OC"
say "== ESP: $ESP ($OS)"

say ""
say "== 1) firmware mem-boot EFI file yang mana =="
if [ "$OS" = "Linux" ]; then
    if command -v efibootmgr >/dev/null 2>&1; then
        efibootmgr -v 2>/dev/null | sed -n '1,14p' | sed 's/^/  /'
    else
        say "  efibootmgr tidak ada"
    fi
    for v in /sys/firmware/efi/efivars/boot-path-* /sys/firmware/efi/efivars/efi-boot-device-*; do
        [ -f "$v" ] || continue
        say "  $(basename "$v"): $(python3 -c "
import sys
b = open(sys.argv[1],'rb').read()[4:]
try: print(b.decode('utf-16-le').rstrip('\x00'))
except Exception: print(b[:64].hex())
" "$v")"
    done
    say "  catatan: kalau boot-path menunjuk ke \\EFI\\OC\\OpenCore.efi di disk lain,"
    say "  maka ESP yang sedang kita periksa bukan ESP yang di-boot."
else
    nvram boot-path 2>/dev/null | sed 's/^/  /' || say "  boot-path: (tidak ada)"
fi

say ""
say "== 2) OpenCore: versi dan daftar yang bisa membatalkan entri =="
if [ -f "$OC/OpenCore.efi" ]; then
    say "  OpenCore.efi: $(ls -l "$OC/OpenCore.efi" | awk '{print $5}') byte, $(stat -c %y "$OC/OpenCore.efi" 2>/dev/null | cut -c1-19)"
    say "  sha256 OpenCore.efi: $(sha256sum "$OC/OpenCore.efi" | cut -c1-32)"
    say "  sha256 BOOTx64.efi  : $(sha256sum "$ESP/EFI/BOOT/BOOTx64.efi" 2>/dev/null | cut -c1-32)"
    python3 - "$OC/OpenCore.efi" <<'PY' | sed 's/^/  /'
import re, sys
b = open(sys.argv[1], 'rb').read()
m = re.findall(rb'OPEN_CORE_[0-9A-Z_]+', b)[:3]
v = re.findall(rb'\b\d+\.\d+\.\d+\b', b)
print("tag:", [x.decode() for x in m] or "(tidak ketemu)")
print("versi kandidat:", [x.decode() for x in v][:5])
PY
else
    say "  OpenCore.efi TIDAK ADA di $OC"
fi
python3 - "$OC/config.plist" "$OC/Kexts" <<'PY' | sed 's/^/  /'
import os, plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
k = d.get('Kernel', {})
for key in ('Block', 'Force', 'Patch'):
    lst = k.get(key) or []
    if key == 'Patch':
        continue
    hits = [e for e in lst if 'roadtek' in str(e.get('Identifier') or e.get('BundlePath') or e.get('Comment') or '').lower()]
    print("Kernel -> %s: %d entri%s" % (key, len(lst), (" | MENYEBUT BroadTek: %s" % hits) if hits else ""))
dbg = (d.get('Misc', {}).get('Debug') or {})
print("Misc -> Debug: Target=%s DisplayLevel=%s SysReport=%s LogModules=%r"
      % (dbg.get('Target'), dbg.get('DisplayLevel'), dbg.get('SysReport'), dbg.get('LogModules')))
sec = (d.get('Misc', {}).get('Security') or {})
print("Misc -> Security: Vault=%s SecureBootModel=%s" % (sec.get('Vault'), sec.get('SecureBootModel')))
e = next((x for x in k.get('Add', []) if 'BroadTek' in (x.get('BundlePath') or '')), None)
print("entri Add BroadTek penuh:", e)
missing = [x.get('BundlePath') for x in k.get('Add', [])
           if x.get('Enabled') and not os.path.isdir(os.path.join(sys.argv[2], x.get('BundlePath') or ''))]
print("entri Enabled yang foldernya tidak ada di Kexts: %s" % (missing or "tidak ada"))
PY

say ""
say "== 3) log OpenCore yang sudah ada =="
found=0
for f in "$OC"/opencore-*.txt "$ESP"/opencore-*.txt; do
    [ -f "$f" ] || continue
    found=1
    say "  $(basename "$f")  ($(wc -l < "$f") baris)"
    grep -iE 'broadtek|lilu|oc: .*inject|failed|skip' "$f" | tail -25 | sed 's/^/    /'
done
[ "$found" -eq 1 ] || say "  tidak ada opencore-*.txt -> logging file belum aktif (lihat --debug-log)"

if [ "$DEBUGLOG" -eq 0 ]; then
    say ""
    say "Untuk membuat OpenCore menulis alasan peng-inject-an ke file:"
    say "  sudo sh $0 --debug-log"
    exit 0
fi

say ""
say "== 4) menyalakan log file OpenCore =="
TMP=$(mktemp); trap 'rm -f "$TMP"' EXIT
python3 - "$OC/config.plist" "$TMP" <<'PY'
import plistlib, sys
src, dst = sys.argv[1], sys.argv[2]
d = plistlib.load(open(src, 'rb'))
dbg = d.setdefault('Misc', {}).setdefault('Debug', {})
t = dbg.get('Target')
t = 0 if t in (None, '') else int(t)
dbg['Target'] = t | 0x43          # console + data hub + file
lvl = dbg.get('DisplayLevel')
lvl = 0 if lvl in (None, '') else int(lvl)
dbg['DisplayLevel'] = lvl | 0x80000002   # INFO, written to the file as well
dbg.setdefault('LogModules', '')
dbg['SysReport'] = True
plistlib.dump(d, open(dst, 'wb'))
print("  Target -> %s, DisplayLevel -> %s, SysReport -> True" % (dbg['Target'], dbg['DisplayLevel']))
PY
BK="$OC/config.plist.pre-ocdebug-$(date +%Y%m%d-%H%M%S)"
cp "$OC/config.plist" "$BK" && say "  cadangan: $BK"
cp "$TMP" "$OC/config.plist" && sync
find "$OC" -name '._*' -delete 2>/dev/null
say ""
say "Selesai. Reboot, lalu jalankan lagi:"
say "  sudo sh $0"
say "bagian 3 akan menampilkan opencore-<tanggal>.txt, termasuk apa yang terjadi"
say "pada BroadTek.kext. Setelah selesai, kembalikan config dengan:"
say "  sudo cp $BK $OC/config.plist"