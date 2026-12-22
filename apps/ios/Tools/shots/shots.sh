#!/bin/bash
# Opens each screen named in shots.txt in the simulator and keeps a picture (or a film) of it. Usage: shots.sh UDID APP OUT
# Every simctl call reads from /dev/null: left alone it swallows the rest of shots.txt.
U="$1"; APP="$2"; OUT="$3"; HERE="$(cd "$(dirname "$0")" && pwd)"; ID=tech.offhours.noctis
LANGS=(-AppleLanguages "(en)" -AppleLocale en_US)
say() { echo "$(date -u +%T) $*" | tee -a "$OUT/shots.log"; }
sim() { xcrun simctl "$@" </dev/null; }
snap() { sim io "$U" screenshot "$1" >/dev/null 2>&1; }
# Something other than an empty black or grey page is on screen: such a picture is much bigger as a file.
drawn() { [ "$(stat -f%z "$1" 2>/dev/null || echo 0)" -gt 260000 ]; }

say "waiting for the simulator"
sim bootstatus "$U" -b >/dev/null
sim status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
sim install "$U" "$APP"; say "installed"
# The first start on a cold simulator takes far longer than the rest, so it is not a picture.
sim launch "$U" $ID -NOCTIS_DEMO tonight "${LANGS[@]}" >/dev/null
for i in $(seq 1 30); do sleep 3; snap "$OUT/warm.png"; drawn "$OUT/warm.png" && break; done
rm -f "$OUT/warm.png"; say "warm after $i tries"

while IFS='|' read -r kind name wait args <&3; do
  case "$kind" in ''|'#'*) continue;; esac
  sim terminate "$U" $ID >/dev/null 2>&1
  if [ "$kind" = film ]; then
    xcrun simctl io "$U" recordVideo --codec h264 --force "$OUT/$name.mp4" </dev/null >/dev/null 2>&1 & rec=$!
    sleep 1.5
    sim launch "$U" $ID $args "${LANGS[@]}" >/dev/null
    sleep "$wait"; kill -INT $rec; wait $rec
  else
    sim launch "$U" $ID $args "${LANGS[@]}" >/dev/null
    sleep "$wait"; snap "$OUT/$name.png"
    for i in 1 2 3 4 5; do drawn "$OUT/$name.png" && break; sleep 3; snap "$OUT/$name.png"; done
    # Full size too, as JPEG (no transparency): the App Store pictures, 1206 x 2622 on an iPhone 17 Pro.
    mkdir -p "$OUT/full"; sips -s format jpeg -s formatOptions 92 "$OUT/$name.png" --out "$OUT/full/$name.jpg" >/dev/null 2>&1
    sips -Z 1400 -s format jpeg -s formatOptions 88 "$OUT/$name.png" --out "$OUT/$name.jpg" >/dev/null 2>&1 && rm -f "$OUT/$name.png"
  fi
  sim spawn "$U" launchctl list 2>/dev/null | grep -q "$ID" || echo "$name: the app was not running at the end" >> "$OUT/crashes.txt"
  say "$name"
done 3< "$HERE/shots.txt"
[ -f "$OUT/crashes.txt" ] && find ~/Library/Logs/DiagnosticReports -name 'NOCTIS*' 2>/dev/null | head -1 | xargs -I{} head -c 60000 {} > "$OUT/crash.ips"
exit 0
