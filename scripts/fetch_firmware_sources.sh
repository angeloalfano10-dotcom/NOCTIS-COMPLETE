#!/usr/bin/env bash
# Puts together the clock's source tree that tests/e2e reads: pinned Xiaozhi + our changes + the Wi-Fi component.
# The same steps as firmware/ai/setup.bat. The tree is gitignored. An existing tree is left exactly as it is.
set -euo pipefail
cd "$(dirname "$0")/../firmware/ai"

XIAOZHI_COMMIT=7e69845d818553ac045efbcde746b22bef6eecf6 # keep in step with setup.bat and firmware-build.yml
WIFI_VERSION=3.3.3                                      # inside Xiaozhi's "~3.3.1"

if [ ! -d xiaozhi-esp32 ]; then
  rm -rf xiaozhi-esp32.tmp
  git init -q xiaozhi-esp32.tmp
  git -C xiaozhi-esp32.tmp fetch -q --depth 1 https://github.com/78/xiaozhi-esp32.git "$XIAOZHI_COMMIT"
  git -C xiaozhi-esp32.tmp -c core.autocrlf=false checkout -q FETCH_HEAD
  for p in xiaozhi-changes ota-changes; do
    git -C xiaozhi-esp32.tmp -c core.autocrlf=false apply --recount --whitespace=nowarn --ignore-whitespace "../noctis-overlay/$p.patch"
  done
  mkdir -p xiaozhi-esp32.tmp/main/boards/noctis
  cp -r noctis-overlay/board/. xiaozhi-esp32.tmp/main/boards/noctis/
  mv xiaozhi-esp32.tmp xiaozhi-esp32
fi

wifi=xiaozhi-esp32/managed_components/78__esp-wifi-connect
if [ ! -f "$wifi/wifi_station.cc" ]; then
  zip=$(mktemp)
  curl -sSfL -o "$zip" "https://components-file.espressif.com/components/78/esp-wifi-connect/$WIFI_VERSION/78__esp-wifi-connect-v$WIFI_VERSION.zip"
  mkdir -p "$wifi"
  unzip -qo "$zip" -d "$wifi"
  rm -f "$zip"
fi
