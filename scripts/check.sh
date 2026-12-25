#!/usr/bin/env bash
# Runs every check that works on a plain Linux/macOS/Git-Bash machine. Run from anywhere: scripts/check.sh
# Not covered here (needs bigger tools): iPhone build (Mac, runs in GitHub Actions), Android build (Android SDK, also in
# Actions), device firmware (ESP-IDF 6.1 on Windows, see firmware/AGENTS.md).
set -u
cd "$(dirname "$0")/.."
fail=0
step() { echo; echo "== $1"; shift; "$@" || { echo "FAILED: $*"; fail=1; }; }

step "website tests"           bash -c 'cd website && npm test --silent'
step "cloud tests"             bash -c 'cd cloud && npm test --silent'
step "hq tests"                bash -c 'cd hq && npm ci --silent && npm test'
step "iPhone copy rules"       python3 apps/ios/Tools/lint/copy_lint.py
step "iPhone store check"      bash -c 'set -o pipefail; python3 apps/ios/Tools/preflight/store_check.py | tail -5'
step "device PC bridge parses" python3 -c "import ast; ast.parse(open('firmware/server/noctis_bridge.py').read())"
step "clock setup tool tests"  python3 -m unittest discover -s tools/clock-setup
step "e2e unit tests"          python3 -m unittest discover -s tests/e2e -p "test_*.py"
step "clock sources for e2e"     scripts/fetch_firmware_sources.sh
step "e2e ci static"           python3 tests/e2e/run_e2e.py --dry-run --ci-static
if command -v swift >/dev/null; then step "NoctisCore tests" swift test --package-path apps/ios/Packages/NoctisCore; fi
if [ -n "${ANDROID_HOME:-}" ]; then step "Android unit tests" bash -c 'cd apps/android && ./gradlew --no-daemon testDebugUnitTest'; fi

echo; [ $fail = 0 ] && echo "All checks passed." || echo "Some checks failed."
exit $fail
