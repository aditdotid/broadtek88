#!/bin/sh
# Can the kext itself be loaded, and what does macOS say? Run in macOS.
#
#   sudo sh /Volumes/shared/uji-muat-broadtek.sh
#
# This bypasses OpenCore: it asks macOS directly to load the very kext that sits
# in the ESP. Two outcomes, both useful:
#   * it loads  -> the kext is fine, and the problem is purely OpenCore's
#                  injection at boot (see cek-oc-inject.sh --debug-log)
#   * it fails  -> the error printed here is the one OpenCore swallowed
# It also prints every BroadTek/Lilu line macOS logged, which is where a plugin
# that was refused while loading would speak.

set -u
ESP=$(mount | awk '$3 ~ /\/Volumes\/EFI/ {print $3; exit}')
[ -n "${ESP:-}" ] || { echo "ESP belum ter-mount. Jalankan dulu cek-esp-broadtek.sh, atau:"; echo "  sudo diskutil mount \$(diskutil list | awk '/EFI/{print \$NF; exit}')"; exit 1; }
K="$ESP/EFI/OC/Kexts/BroadTek.kext"
[ -d "$K" ] || { echo "tidak ada $K"; exit 1; }

echo "== 0) kext yang diuji =="
echo "  $K"
shasum -a 256 "$K/Contents/MacOS/BroadTek" | sed 's/^/  /'

echo
echo "== 1) Lilu termuat? =="
L=$(kmutil showloaded --list-only 2>/dev/null | grep -i lilu)
if [ -n "$L" ]; then printf '%s\n' "$L" | sed 's/^/  /'; else echo "  Lilu TIDAK termuat (plugin tidak akan jalan)"; fi

echo
echo "== 2) periksa dependensi tanpa memuat (kextutil -n -v) =="
kextutil -n -v "$K" 2>&1 | sed 's/^/  /' | head -40

echo
echo "== 3) coba muat sungguhan =="
kmutil load -p "$K" 2>&1 | sed 's/^/  /'
sleep 3
echo "  -- apakah sekarang muncul:"
B=$(kmutil showloaded --list-only 2>/dev/null | grep -i broadtek)
if [ -n "$B" ]; then printf '%s\n' "$B" | sed 's/^/    /'; else echo "    masih tidak muncul"; fi
ioreg -l 2>/dev/null | grep -o '"broadtek-[a-z-]*" = [^;]*' | sort -u | sed 's/^/    /' || true

echo
echo "== 4) apa kata log macOS =="
log show --last 5m --info --predicate 'eventMessage CONTAINS "BroadTek" OR eventMessage CONTAINS "broadtek"' 2>/dev/null \
    | tail -30 | sed 's/^/  /'
echo "  -- dan pesan Lilu:"
log show --last 5m --info 2>/dev/null | grep -i 'lilu' | tail -15 | sed 's/^/  /'

echo
echo "== 5) keadaan gerbang sekarang =="
log show --last 3m --info --predicate 'process == "bluetoothd"' 2>/dev/null \
    | grep -cE 'Stack is not ready|Stack is not started' | sed 's/^/  baris "Stack is not ready\/started": /'
echo "  (kalau kext baru berhasil dimuat, keluar-masuk Bluetooth sekali lalu"
echo "   periksa lagi: barisnya harus berhenti muncul kalau gerbangnya terbuka)"