#!/bin/sh
# AirDrop probe: what the Mac says about itself, and what it does during an
# attempt. Read-only; the only file it writes is under the shared volume.
#
#   sh /Volumes/shared/airdrop-probe.sh            # snapshot
#   sh /Volumes/shared/airdrop-probe.sh --watch 90 # snapshot + 90 s of logs,
#                                                  # while you try iPhone -> Mac
#
# With --watch, start it, then immediately do the AirDrop attempt from the
# iPhone. It also samples awdl0's byte counters, so a transfer that does start
# gives a throughput number instead of "lambat".

set -u

OUT=${OUT:-/Volumes/shared/broadtek-airdrop}
WATCH=0
if [ "${1:-}" = "--watch" ]; then
    WATCH=${2:-90}
fi

mkdir -p "$OUT" || { echo "cannot write $OUT" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
say() { printf '%s\n' "$*" | tee -a "$OUT/probe.txt"; }

: > "$OUT/probe.txt"
say "# AirDrop probe $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
sw_vers | tee -a "$OUT/probe.txt"

# 1. The single most common reason an iPhone does not list a Mac: the Mac's
#    own receiving setting. Contacts Only hides it from devices that are not
#    in the Mac's contacts, and the iPhone's Apple ID usually is not.
say ""
say "## AirDrop discoverability (Mac side)"
if have defaults; then
    defaults read com.apple.sharingd DiscoverableMode 2>/dev/null \
        | sed 's/^/DiscoverableMode = /' | tee -a "$OUT/probe.txt" \
        || say "DiscoverableMode: not set (macOS default is Contacts Only)"
    defaults read com.apple.sharingd 2>/dev/null | grep -iE 'discover|airdrop' \
        | tee -a "$OUT/probe.txt"
fi
say "  (Finder > AirDrop shows the same setting; 'Everyone' is what a test needs)"
say "  (the AirDrop window must stay open while the iPhone looks for the Mac)"

# 2. Is BroadTek even loaded, and what did it do. btd-pages-patched must be 2;
#    adv-injected must move. An empty counter list means the kext is not
#    running, and then nothing else in this file is about this kext.
say ""
say "## BroadTek load state"
if have kextstat; then
    kextstat 2>/dev/null | grep -i broadtek | tee -a "$OUT/probe.txt" \
        || say "kextstat: BroadTek is NOT loaded"
fi
say ""
say "## BroadTek counters"
if have ioreg; then
    props=$(ioreg -l 2>/dev/null | grep -oE '"broadtek-[a-z-]+" = [^;]+' | sort -u)
    if [ -n "$props" ]; then
        printf '%s\n' "$props" | tee -a "$OUT/probe.txt"
    else
        say "NO broadtek-* property found: the kext is not running, so nothing"
        say "below is about it. Check EFI/OC/Kexts + Kernel -> Add (after Lilu),"
        say "then boot with the kext present and run this again."
    fi
fi

# 3. The radio: channel and width decide the ceiling for AWDL throughput.
say ""
say "## Wi-Fi / AWDL"
if have ioreg; then
    ioreg -l 2>/dev/null | grep -oE '"(IO80211(Channel|ChannelBandwidth|ChannelFrequency|SSID|DriverVersion|VirtualInterfaceRole)|awdl[A-Za-z]*)" = [^;]+' \
        | sort -u | tee -a "$OUT/probe.txt"
fi
have ifconfig && ifconfig awdl0 2>/dev/null | tee -a "$OUT/probe.txt"
if have netstat; then
    netstat -ibn -I awdl0 2>/dev/null | tail -1 | tee -a "$OUT/probe.txt"
    netstat -ibn -I en0 2>/dev/null | tail -1 | tee -a "$OUT/probe.txt"
fi

# 4. Optional: watch the attempt. Without this the logs are hearsay.
if [ "$WATCH" -gt 0 ] && have log; then
    say ""
    say "## Watching for ${WATCH}s: do the iPhone -> Mac attempt now"
    b0=$(netstat -ibn -I awdl0 2>/dev/null | tail -1 | awk '{print $7" "$10}')
    log stream --info --style compact \
        --predicate 'process == "sharingd" OR process == "bluetoothd" OR process == "AirDrop"' \
        > "$OUT/watch.log" 2>/dev/null &
    LOGPID=$!
    sleep "$WATCH"
    kill "$LOGPID" 2>/dev/null
    wait "$LOGPID" 2>/dev/null
    b1=$(netstat -ibn -I awdl0 2>/dev/null | tail -1 | awk '{print $7" "$10}')
    say "awdl0 counters before: $b0"
    say "awdl0 counters after:  $b1"
    say "  (fields are interface-cumulative ibytes/obytes; the difference over"
    say "   ${WATCH}s is the transfer, if one happened)"
    grep -iE 'awdl|airdrop|bonjour|discover|ble|advert|stack is not|stackdidstart' "$OUT/watch.log" \
        | head -200 > "$OUT/watch-filtered.log"
    say "  watch-filtered.log: $(wc -l < "$OUT/watch-filtered.log") line(s)"
fi

say ""
say "files in $OUT:"
ls -1 "$OUT" | sed 's/^/  /' | tee -a "$OUT/probe.txt"