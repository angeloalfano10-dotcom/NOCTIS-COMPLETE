#!/bin/bash
# Opens each screen named in shots.txt in the simulator and keeps a picture (or a film) of it. Usage: shots.sh UDID APP OUT
U="$1"; APP="$2"; OUT="$3"; HERE="$(cd "$(dirname "$0")" && pwd)"; ID=tech.offhours.noctis
xcrun simctl bootstatus "$U" -b >/dev/null
xcrun simctl status_bar "$U" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
xcrun simctl install "$U" "$APP"
while IFS='|' read -r kind name wait args; do
  case "$kind" in ''|'#'*) continue;; esac
  xcrun simctl terminate "$U" $ID >/dev/null 2>&1
  if [ "$kind" = film ]; then
    xcrun simctl io "$U" recordVideo --codec h264 --force "$OUT/$name.mp4" >/dev/null 2>&1 & rec=$!
    sleep 1.5
    xcrun simctl launch "$U" $ID $args -AppleLanguages "(en)" -AppleLocale en_US >/dev/null
    sleep "$wait"; kill -INT $rec; wait $rec
  else
    xcrun simctl launch "$U" $ID $args -AppleLanguages "(en)" -AppleLocale en_US >/dev/null
    sleep "$wait"
    xcrun simctl io "$U" screenshot "$OUT/$name.png" >/dev/null 2>&1
    sips -Z 1400 -s format jpeg -s formatOptions 88 "$OUT/$name.png" --out "$OUT/$name.jpg" >/dev/null 2>&1 && rm -f "$OUT/$name.png"
  fi
  xcrun simctl spawn "$U" launchctl list 2>/dev/null | grep -q "$ID" || echo "$name: the app was not running at the end" >> "$OUT/crashes.txt"
done < "$HERE/shots.txt"
ls -la "$OUT"; exit 0
