#!/bin/sh
# Apakah BroadTek termuat, dan apakah gerbang LE advertising-nya terbuka?
#
#   sh /Volumes/shared/cek-broadtek-hasil.sh        # di macOS, setelah reboot
#
# Read-only. Menjalankan dua perintah yang biasa dipakai:
#   kextstat | grep -i broadtek
#   ioreg -l | grep -E 'broadtek-(btd-set|btd-pages-patched)'
# lalu menambah konteks yang menentukan: properti broadtek-* yang lain, dan
# log bluetoothd 2 menit terakhir (baris "Stack is not ready" vs stackDidStart).
# Keluarannya juga disimpan ke /Volumes/shared/broadtek-hasil-<waktu>.txt.

set -u
OUT=${OUT:-/Volumes/shared/broadtek-hasil-$(date +%Y%m%d-%H%M%S).txt}
say() { printf '%s\n' "$*" | tee -a "$OUT"; }

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Skrip ini harus dijalankan di macOS: kextstat dan ioreg tidak ada di Linux."
    exit 1
fi

: > "$OUT"
say "# BroadTek hasil cek, $(date '+%Y-%m-%d %H:%M:%S %Z')"
sw_vers | sed 's/^/# /' | tee -a "$OUT" >/dev/null
say ""

say "== 1) kextstat | grep -i broadtek =="
K=$(kextstat 2>/dev/null | grep -i broadtek)
if [ -n "$K" ]; then
    printf '%s\n' "$K" | tee -a "$OUT"
else
    say "  (kosong: org.franciumos.BroadTek TIDAK termuat)"
fi
say ""

say "== 2) ioreg: properti broadtek-* =="
P=$(ioreg -l 2>/dev/null | grep -o '"broadtek-[a-z-]*" = [^;]*')
if [ -n "$P" ]; then
    printf '%s\n' "$P" | sort -u | tee -a "$OUT"
    get() { printf '%s\n' "$P" | sed -n "s/.*\"$1\" = //p" | head -1 | sed 's/[[:space:]]*$//'; }
    started=$(get broadtek-started)
    build=$(get broadtek-build)
    sets=$(get broadtek-btd-sets)
    set=$(get broadtek-btd-set)
    pages=$(get broadtek-btd-pages-patched)
    restored=$(get broadtek-btd-pages-restored)
    advaddr=$(get broadtek-adv-addr)
    inj=$(get broadtek-adv-injected)
else
    say "  (tidak ada properti broadtek-* : plugin tidak jalan)"
    started=; build=; sets=; set=; pages=; restored=; advaddr=; inj=
fi
say ""

say "== 3) log bluetoothd 2 menit terakhir =="
if command -v log >/dev/null 2>&1; then
    L=$(log show --last 2m --info --predicate 'process == "bluetoothd"' 2>/dev/null)
    notready=$(printf '%s\n' "$L" | grep -cE 'Stack is not ready|Stack is not started')
    startedadv=$(printf '%s\n' "$L" | grep -c 'Started advertising')
    didstart=$(printf '%s\n' "$L" | grep -c 'stackDidStart')
    bad=$(
        printf '%s\n' "$L" | grep -E 'stackDidStart\(\) -- status != OI_OK|status = 0x0098' | tail -2
    )
    say "  'Stack is not ready/started': $notready"
    say "  'Started advertising':        $startedadv"
    say "  'stackDidStart' muncul:       $didstart"
    [ -n "$bad" ] && printf '%s\n' "$bad" | sed 's/^/  gagal: /' | tee -a "$OUT"
else
    notready=-1; startedadv=-1
fi
say ""

say "== kesimpulan =="
say "  kext termuat        : ${started:-TIDAK}${build:+ (build $build)}"
say "  set pola yang cocok : ${set:-TIDAK ADA}"
say "  halaman ditambal    : ${pages:-0}   (2 = kedua site kena)"
say "  halaman di-restore  : ${restored:-0}   (naik kalau page divalidasi ulang)"
say "  advaddr aktif       : ${advaddr:-?}"
say "  perintah 0x2035     : ${inj:-?} dikirim"
if [ -z "${started:-}" ]; then
    say ""
    say "  Kext tidak termuat. Yang diperiksa:"
    say "    1. hash kext di ESP vs rilis:  sudo sh /Volumes/shared/cek-esp-broadtek.sh"
    say "    2. log OpenCore:               /Volumes/NO NAME/EFI/OC/opencore-*.txt"
    say "       (cari baris 'Prelinked injection BroadTek.kext')"
elif [ "${pages:-0}" = "2" ]; then
    say ""
    say "  Gerbang LE advertising terbuka (kedua call site ditambal)."
    if [ "${notready:-0}" -gt 0 ] 2>/dev/null; then
        say "  Tapi log masih memuat $notready baris 'Stack is not ready' dari periode ini;"
        say "  restart bluetoothd lalu cek lagi:  sudo pkill bluetoothd; sleep 8"
    else
        say "  Log tidak lagi memuat 'Stack is not ready'."
    fi
    say ""
    say "  Langkah berikutnya: uji AirDrop, sambil merekam:"
    say "    sh /Volumes/shared/airdrop-probe.sh --watch 90"
else
    say ""
    say "  Kext termuat tapi halaman tidak ditambal (${pages:-0} dari 2)."
    say "  Berarti set pola tidak cocok dengan bluetoothd build ini — kirim file ini"
    say "  beserta keluaran: python3 tools/btd_sites.py <bluetoothd> --check-only"
fi
say ""
say "# keluaran disimpan di $OUT"