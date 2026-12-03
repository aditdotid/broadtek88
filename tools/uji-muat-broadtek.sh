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
# kmutil load needs root; re-exec rather than fail with KMErrorDomain 71
if [ "$(id -u)" != "0" ]; then
    echo "perlu root (kmutil load); menjalankan ulang dengan sudo..."
    exec sudo sh "$0" "$@"
fi
# The ESP has whatever label it came with -- on this machine "NO NAME" -- so it
# is found by content, not by name, and mounted here if it is not mounted yet.
ESP=${ESP:-}
if [ -z "$ESP" ]; then
    for m in /Volumes/*; do
        [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
    done
fi
if [ -z "$ESP" ]; then
    RP=$(diskutil info / 2>/dev/null | awk -F: '/Part of Whole/ {gsub(/ /,"",$2); print $2}')
    EP=$(diskutil list "$RP" 2>/dev/null | awk '/EFI/ {print $NF; exit}')
    if [ -n "${EP:-}" ]; then
        echo "ESP belum ter-mount; memount $EP ..."
        diskutil mount "$EP" 2>&1 | sed 's/^/  /'
        for m in /Volumes/*; do
            [ -f "$m/EFI/OC/config.plist" ] && { ESP="$m"; break; }
        done
    fi
fi
[ -n "$ESP" ] || { echo "ESP OpenCore tidak ketemu. Coba: diskutil list, lalu sudo diskutil mount <diskXs1>"; exit 1; }
echo "volume ESP: $ESP"
K="$ESP/EFI/OC/Kexts/BroadTek.kext"
[ -d "$K" ] || { echo "tidak ada $K di volume itu"; exit 1; }

echo "== 0) kext yang diuji =="
echo "  $K"
shasum -a 256 "$K/Contents/MacOS/BroadTek" | sed 's/^/  /'

echo
echo "== 1) Lilu termuat? =="
L=$(kmutil showloaded --list-only 2>/dev/null | grep -i lilu)
if [ -n "$L" ]; then printf '%s\n' "$L" | sed 's/^/  /'; else echo "  Lilu TIDAK termuat (plugin tidak akan jalan)"; fi

echo
echo "== 2) salin ke lokasi yang bisa dimiliki root =="
# The kext lives on a FAT volume, where every file reads as 99:99 (_unknown).
# kernelmanagerd refuses to load such a kext ("Invalid ownership (99:99) should
# be (0:0)"), which has nothing to do with the kext or with OpenCore, which
# reads the FAT directly. So the test uses a root-owned copy.
T=/tmp/BroadTek-uji.kext
rm -rf "$T"
cp -R "$K" "$T"
chown -R root:wheel "$T"
chmod -R go-w "$T"
echo "  copy: $T"
ls -l "$T/Contents/MacOS/BroadTek" | sed 's/^/  /'

echo
echo "== 3) coba muat sungguhan =="
kmutil load -p "$T" 2>&1 | sed 's/^/  /'
sleep 3
echo "  -- apakah sekarang muncul:"
B=$(kmutil showloaded --list-only 2>/dev/null | grep -i broadtek)
if [ -n "$B" ]; then printf '%s\n' "$B" | sed 's/^/    /'; else echo "    masih tidak muncul"; fi
ioreg -l 2>/dev/null | grep -o '"broadtek-[a-z-]*" = [^;]*' | sort -u | sed 's/^/    /' || true

echo "  (kalau sudah berhasil dimuat, kext ini hilang lagi setelah reboot)"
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