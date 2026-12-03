#!/bin/sh
# Collect what pattern cutting and diagnosis need, on the Mac being targeted.
#
# Run it from macOS (double-click works too, it is a .command-compatible sh):
#     sh /Volumes/shared/broadtek-dump.sh
# Output goes to /Volumes/shared/broadtek-dump/ by default.
#
# It copies /usr/sbin/bluetoothd's x86_64 slice, which is what BroadTek patches,
# and records the build string so the pattern set can be named after it. Apart
# from that it only reads: nothing is loaded, changed or sent anywhere.

set -u

OUT=${1:-/Volumes/shared/broadtek-dump}
mkdir -p "$OUT" || { echo "cannot write $OUT" >&2; exit 1; }

say() { printf '%s\n' "$*" | tee -a "$OUT/summary.txt"; }
have() { command -v "$1" >/dev/null 2>&1; }

: > "$OUT/summary.txt"

say "# BroadTek dump, $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
sw_vers 2>/dev/null | tee "$OUT/sw_vers.txt" >> "$OUT/summary.txt"
uname -a > "$OUT/uname.txt" 2>/dev/null

# 1. The binary itself. The patterns are cut from this exact file, and its
#    SHA-256 is what the generated header records.
SRC=/usr/sbin/bluetoothd
if [ -r "$SRC" ]; then
    # lipo is only worth trying if it really runs: on a Mac without the Xcode
    # command line tools it exists as a stub that asks to install them. The
    # pattern tool reads a universal binary itself, so the copy is enough.
    cp "$SRC" "$OUT/bluetoothd.x86_64"
    if have lipo && lipo -thin x86_64 "$SRC" -output "$OUT/bluetoothd.x86_64.thin" 2>"$OUT/lipo.err" \
       && [ -s "$OUT/bluetoothd.x86_64.thin" ]; then
        mv "$OUT/bluetoothd.x86_64.thin" "$OUT/bluetoothd.x86_64"
        say "bluetoothd: thinned to x86_64 with lipo"
    else
        rm -f "$OUT/bluetoothd.x86_64.thin"
        say "bluetoothd: kept as it is (lipo unavailable or refused); the pattern"
        say "            tool takes the x86_64 slice out of a universal binary itself"
    fi
    have shasum && shasum -a 256 "$OUT/bluetoothd.x86_64" | tee "$OUT/bluetoothd.x86_64.sha256" >> "$OUT/summary.txt"
    have file && file "$OUT/bluetoothd.x86_64" | tee -a "$OUT/summary.txt"
    say "bluetoothd: $(ls -l "$OUT/bluetoothd.x86_64" | awk '{print $5}') bytes copied"
else
    say "bluetoothd: NOT READABLE (SIP or missing file) -- tell the operator"
fi

# 2. What is loaded and how the machine is set up.
have kextstat && kextstat 2>/dev/null | grep -Ei 'rtw|80211|skywalk|lilu|broadtek|bluetool|realtek' > "$OUT/kextstat.txt"
nvram boot-args 2>/dev/null | tee "$OUT/boot-args.txt" >> "$OUT/summary.txt"
csrutil status 2>/dev/null | tee -a "$OUT/summary.txt"
sysctl kern.osproductversion kern.osbuildversion 2>/dev/null | tee "$OUT/kernel.txt" >> "$OUT/summary.txt"

# 3. Bluetooth: which controller, over which transport, and what bluetoothd
#    calls it.
have system_profiler && system_profiler SPBluetoothDataType > "$OUT/bluetooth.txt" 2>/dev/null
have ioreg && ioreg -r -c IOUSBHostDevice -l 2>/dev/null \
    | grep -Ei '"(USB Product Name|USB Vendor Name|idVendor|idProduct|bDeviceClass|locationID)"' \
    > "$OUT/usb-bluetooth.txt"

# 4. Wi-Fi side, because AirDrop needs AWDL from the driver as well as BLE from
#    this one.
have system_profiler && system_profiler SPAirPortDataType > "$OUT/airport.txt" 2>/dev/null
have ifconfig && ifconfig -a > "$OUT/ifconfig.txt" 2>/dev/null
have ioreg && ioreg -l 2>/dev/null | grep -Ei '"(broadtek-|IO80211|awdl)' > "$OUT/ioreg-broadtek.txt"

# 5. The two log lines that decide whether anything is left to debug: the
#    advertising gate and the per-set address command.
if have log; then
    log show --last 30m --info --predicate 'process == "bluetoothd"' 2>/dev/null \
        | grep -Ei 'stack is not|LeBroadcaster|Set Advertising Set Random|Started advertising|BD_VSC_' \
        > "$OUT/bluetoothd-adv.log"
fi

say ""
say "files written to $OUT:"
ls -1 "$OUT" | sed 's/^/  /' | tee -a "$OUT/summary.txt"
say ""
say "Send back: bluetoothd.x86_64, summary.txt, and the .sha256 file."