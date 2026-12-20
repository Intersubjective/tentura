#!/usr/bin/env bash
# Automated Flutter web test on one adb-connected phone or emulator with
# Chrome and a software keyboard enabled. Use a matching ChromeDriver.
set -euo pipefail
cd "$(dirname "$0")/../.."
port=${ANDROID_WEB_PORT:-8896}
driver_port=${ANDROID_DRIVER_PORT:-4446}
driver=${CHROMEDRIVER:-../../.local/chromedriver/chromedriver}
[[ $(adb get-state) == device ]] || { echo 'Connect one Android test device.' >&2; exit 2; }
# Use adb reverse even on emulators so the browser uses the dev server's
# localhost origin. ChromeDriver must not resize or emulate the viewport.
adb reverse --no-rebind "tcp:$port" "tcp:$port"
entry="tentura_web_e2e_ime_$$.dart"
cleanup() {
  rm -f -- "$entry"
  adb reverse --remove "tcp:$port" || true
  if [[ -n ${driver_pid:-} ]]; then
    kill "$driver_pid" 2>/dev/null || true
    wait "$driver_pid" || true
  fi
}
trap cleanup EXIT
"$driver" --port="$driver_port" &
driver_pid=$!
# DDC needs a client-root entry point for relative imports into test/.
printf "export 'integration_test/support/request_composer_web.dart' show main;\n" >"$entry"
timeout --kill-after=15s 5m bash ../../scripts/with_web_compiler_tmp.sh flutter drive \
  -d web-server --browser-name=android-chrome --no-android-emulator \
  --web-port="$port" --driver-port="$driver_port" \
  --driver=test_driver/integration_test.dart --target="$entry" \
  --dart-define-from-file=env/integration-web.env \
  --dart-define=REQUIRE_ANDROID_IME=true
