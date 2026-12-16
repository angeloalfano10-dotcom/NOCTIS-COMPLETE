#!/usr/bin/env bash
# Runs the app's protocol code against the real NOCTIS bridge (its phone side) over a local stand-in for ntfy.sh.
#   NOCTIS_BRIDGE_DIR=/path/to/server Tools/e2e/run.sh
# Needs: python3 with the bridge's requirements (cryptography, websockets, python-dotenv, tzlocal), and swift.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
: "${NOCTIS_BRIDGE_DIR:?set NOCTIS_BRIDGE_DIR to the folder with noctis_bridge.py}"
port="${PORT:-18099}"
python3 "$here/mock_ntfy.py" "$port" & relay=$!
trap 'kill $relay ${bridge:-} 2>/dev/null || true' EXIT
sleep 1
log="$(mktemp)"
NOCTIS_RELAY="http://127.0.0.1:$port/" python3 "$here/run_bridge.py" > "$log" 2>&1 & bridge=$!
for _ in $(seq 1 50); do grep -q '^CODE ' "$log" && break; sleep 0.2; done
code="$(sed -n 's/^CODE //p' "$log" | head -1)"
[ -n "$code" ] || { echo "the bridge didn't start:"; cat "$log"; exit 1; }
echo "bridge up, code $code"
cd "${PACKAGE_DIR:-$here/../../Packages/NoctisCore}"
NOCTIS_E2E_RELAY="http://127.0.0.1:$port/" NOCTIS_E2E_CODE="$code" swift test --filter BridgeE2ETests
