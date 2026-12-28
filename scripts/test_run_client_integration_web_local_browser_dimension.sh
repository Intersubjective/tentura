#!/usr/bin/env bash
# Behavioural tests for the per-target browser window size of
# scripts/run_client_integration_web_local.sh. Targets that assert a phone
# viewport get a phone-sized headless Chrome window unless BROWSER_DIMENSION
# is set explicitly:
#   - constellation_trust_chain_edges_phone_test.dart asserts a 375x667 app
#     viewport; local headless Chrome uses 143 px, so the window is 375x810.
#   - fact history, fact picker and quoted photo album use the same viewport.
#   - request_threads_navigation_test.dart keeps its 390x844 window.
#   - the short Requests journey gets a short landscape window.
#   - other targets keep the 1600x1024 default.
# An explicit BROWSER_DIMENSION always wins. Everything the runner shells out
# to is stubbed (same style as the no-sandbox test).
set -euo pipefail

REAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${REAL_ROOT}/scripts/run_client_integration_web_local.sh"
[[ -f "$SCRIPT" ]] || { echo "missing $SCRIPT" >&2; exit 1; }

fail() { echo "FAIL: $1" >&2; [[ -f "${OUT:-}" ]] && sed 's/^/  out: /' "$OUT" >&2; exit 1; }
ok() { echo "OK: $1"; }

TMP_BASE="$(mktemp -d)"
export TMPDIR="$TMP_BASE"
trap 'rm -rf "$TMP_BASE"' EXIT

stub() {
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"
  chmod +x "$1"
}

PHONE_TARGET=integration_test/constellation_trust_chain_edges_phone_test.dart
FACT_HISTORY_TARGET=integration_test/fact_history_phone_web_test.dart
FACT_PICKER_TARGET=integration_test/fact_pick_from_available_test.dart
FACT_ALBUM_TARGET=integration_test/fact_quote_photo_album_test.dart
THREADS_TARGET=integration_test/request_threads_navigation_test.dart
OTHER_TARGET=integration_test/placement_probe_test.dart
SHARED_FIXTURE_TARGET=integration_test/constellation_sheet_frames_web_test.dart
SHEET_PILOT_TARGET=integration_test/sheet_pilot_interaction_web_test.dart
SHORT_REQUESTS_TARGET=integration_test/requests_short_viewport_web_test.dart

# run_case <name> <target> [BROWSER_DIMENSION value]
# Sets T, ROOT, OUT, EVENTS, RC. Runs the runner against a single target.
run_case() {
  local name="$1" target="$2" dimension="${3:-}"

  T="$TMP_BASE/$name"
  ROOT="$T/root"
  OUT="$T/out.log"
  EVENTS="$T/events.log"
  local BIN="$T/bin"
  mkdir -p "$ROOT/scripts" "$ROOT/packages/client" "$BIN"
  : >"$EVENTS"
  cp "$SCRIPT" "$REAL_ROOT/scripts/"{hasura_apply_metadata,with_web_compiler_tmp}.sh "$ROOT/scripts/"
  mkdir -p "$ROOT/hasura"
  cp "$REAL_ROOT/hasura/metadata.json" "$ROOT/hasura/"
  cat >"$ROOT/.env" <<'EOF'
QA_AUTH_ENABLED=true
QA_SIMPLE_LOGIN_MODE=true
QA_AUTH_TOKEN=tok
EOF

  stub "$ROOT/scripts/run-server-local.sh" 'exit 0'
  cat >"$BIN/curl" <<'EOF'
#!/usr/bin/env bash
url="" write_out="" output=""
while (($#)); do
  case "$1" in
    http*) url="$1"; shift ;;
    -w|--write-out) write_out="$2"; shift 2 ;;
    -o|--output) output="$2"; shift 2 ;;
    *) shift ;;
  esac
done
case "$url" in
  */v1/metadata)
    body="{\"is_consistent\":true,\"inconsistent_objects\":[]}"
    if [[ -n "$output" ]]; then
      printf "%s" "$body" >"$output"
    else
      printf "%s" "$body"
    fi
    printf "%b" "${write_out//\%\{http_code\}/200}"
    exit 0
    ;;
  */api/v2/graphql)
    echo '{"data":{"__type":{"name":"ConstellationAnchorOpInput","kind":"INPUT_OBJECT"},"__schema":{"mutationType":{"fields":[{"name":"constellationAnchorsApply"}]}},"post":{"name":"ConstellationPost","fields":[{"name":"coverThumb"}]},"peer":{"name":"ConstellationPeer","fields":[{"name":"autoTagKinds"}]}}}'
    exit 0
    ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$BIN/curl"

  # Force a mixed-case suffix if the runner uses the old entrypoint template.
  # Leave unrelated temporary files to the real mktemp.
  stub "$BIN/mktemp" 'case "${1:-}" in
  */tentura_web_e2e_XXXXXXXX.dart)
    path="${1/XXXXXXXX/aBcD1234}"
    (umask 077; set -o noclobber; : >"$path") || exit 1
    printf "%s\n" "$path" ;;
  *) exec "$REAL_MKTEMP" "$@" ;;
esac'

  stub "$BIN/flutter" 'echo "flutter $*" >>"$EVENTS"
for arg in "$@"; do
  case "$arg" in
    --target=*)
      entrypoint="${arg#--target=}"
      if [[ "$entrypoint" != */* && -f "$entrypoint" ]]; then
        printf "entrypoint|%s\n" "$entrypoint" >>"$EVENTS"
        cat -- "$entrypoint" >>"$EVENTS"
      fi ;;
  esac
done'
  stub "$BIN/docker" 'exit 0'
  stub "$BIN/google-chrome" 'echo "Google Chrome 120.0.1.2"'
  stub "$ROOT/.local/chromedriver/chromedriver" 'echo "ChromeDriver 120.0.1.2"'
  stub "$BIN/ss" 'exit 0'
  # Never touch the host's processes or ports.
  stub "$BIN/pgrep" 'exit 1'
  stub "$BIN/pkill" 'exit 0'
  stub "$BIN/fuser" 'exit 1'
  stub "$BIN/lsof" 'exit 1'

  local -x REAL_MKTEMP
  REAL_MKTEMP=$(command -v mktemp)
  set +e
  if [[ -n "$dimension" ]]; then
    env -u HASURA_URL -u METADATA_FILE TENTURA_WEB_E2E_WASM=0 BROWSER_DIMENSION="$dimension" PATH="$BIN:$PATH" EVENTS="$EVENTS" T_DIR="$T" \
      timeout 45 bash "$ROOT/scripts/run_client_integration_web_local.sh" \
      "$target" >"$OUT" 2>&1
  else
    env -u BROWSER_DIMENSION -u HASURA_URL -u METADATA_FILE TENTURA_WEB_E2E_WASM=0 PATH="$BIN:$PATH" EVENTS="$EVENTS" T_DIR="$T" \
      timeout 45 bash "$ROOT/scripts/run_client_integration_web_local.sh" \
      "$target" >"$OUT" 2>&1
  fi
  RC=$?
  set -e
}

flutter_line() { grep '^flutter' "$EVENTS" || true; }

# expect_dimension <label> <target> <dimension>
expect_dimension() {
  local label="$1" target="$2" dimension="$3"
  [[ "$RC" -eq 0 ]] || fail "$label: run must succeed (rc=$RC)"
  [[ "$(grep -c '^flutter' "$EVENTS")" -eq 1 ]] || fail "$label: flutter drive must run once"
  grep -Fxq "export '$target' show main;" "$EVENTS" \
    || fail "$label: flutter drive must import $target from a client-root debug entrypoint"
  ! flutter_line | grep -Eq -- ' --(profile|release)( |$)' \
    || fail "$label: the default runner must use debug mode"
  local entrypoint
  entrypoint=$(sed -n 's/^entrypoint|//p' "$EVENTS")
  [[ "$entrypoint" =~ ^tentura_web_e2e_[a-z0-9_]+\.dart$ ]] \
    || fail "$label: the debug entrypoint visible during flutter drive must satisfy Dart file_names (got $entrypoint)"
  [[ ! -e "$ROOT/packages/client/$entrypoint" ]] \
    || fail "$label: the generated entrypoint must be removed after the run"
  flutter_line | grep -q -- "--browser-dimension=$dimension\( \|$\)" \
    || fail "$label: flutter drive must get --browser-dimension=$dimension, got: $(flutter_line)"
  grep -qF "=== flutter drive: $target (browser $dimension)" "$OUT" \
    || fail "$label: log must read '=== flutter drive: $target (browser $dimension)'"
}

check_short_requests_default() {
  run_case short_requests_default "$SHORT_REQUESTS_TARGET"
  [[ "$RC" -eq 0 ]] || fail "short Requests: run must succeed (rc=$RC)"
  local dimension
  dimension=$(flutter_line | sed -nE 's/.* --browser-dimension=([^ ]+).*/\1/p')
  # Match the exact MediaQuery size in requests_short_viewport_web_test.dart.
  # Outer-window heights, including 518, do not pin that content size.
  [[ "$dimension" =~ ^667x375@([1-9][0-9]*(\.[0-9]+)?|0\.[0-9]*[1-9][0-9]*)$ ]] ||
    fail "short Requests needs a 667x375 emulated content viewport by default; got ${dimension:-no browser dimension}"
  expect_dimension "short Requests, BROWSER_DIMENSION unset" "$SHORT_REQUESTS_TARGET" "$dimension"
  ok "short Requests receives its own viewport without an override"
}

if [[ "${1:-}" == --short-requests-only ]]; then
  check_short_requests_default
  exit 0
fi

run_case fact_history_default "$FACT_HISTORY_TARGET"
expect_dimension "fact history, BROWSER_DIMENSION unset" "$FACT_HISTORY_TARGET" 375x810
grep -qF "PASS: $FACT_HISTORY_TARGET" "$OUT" \
  || fail "fact history: runner must report PASS when flutter drive succeeds"
ok "fact history defaults to a 375x810 window (a 375x667 app viewport)"
[[ "${1:-}" != --fact-history-only ]] || exit 0

run_case fact_picker_default "$FACT_PICKER_TARGET"
expect_dimension "fact picker" "$FACT_PICKER_TARGET" 375x810
run_case fact_album_default "$FACT_ALBUM_TARGET"
expect_dimension "quoted photo album" "$FACT_ALBUM_TARGET" 375x810
ok "fact picker and quoted photo album get a 375x810 window without an override"

run_case field_sheet_default "$SHARED_FIXTURE_TARGET"
expect_dimension "field sheets" "$SHARED_FIXTURE_TARGET" 375x667@1
flutter_line | grep -qF -- '--driver=test_driver/constellation_sheet_frames_web.dart' \
  || fail "field sheets: runner must keep the dedicated touch driver"
run_case sheet_pilot_default "$SHEET_PILOT_TARGET"
expect_dimension "sheet pilot" "$SHEET_PILOT_TARGET" 1600x1024
ok "both sheet scenarios with sibling fixtures use a client-root debug entrypoint"

run_case phone_default "$PHONE_TARGET"
expect_dimension "phone smoke, BROWSER_DIMENSION unset" "$PHONE_TARGET" 375x810
ok "phone smoke defaults to a 375x810 window (a 375x667 app viewport)"

run_case phone_explicit "$PHONE_TARGET" 1280x800
expect_dimension "phone smoke, BROWSER_DIMENSION=1280x800" "$PHONE_TARGET" 1280x800
ok "an explicit BROWSER_DIMENSION wins for the phone smoke"

run_case threads_default "$THREADS_TARGET"
expect_dimension "request threads, BROWSER_DIMENSION unset" "$THREADS_TARGET" 390x844
ok "request threads journey still defaults to 390x844"

run_case other_default "$OTHER_TARGET"
expect_dimension "other target, BROWSER_DIMENSION unset" "$OTHER_TARGET" 1600x1024
ok "any other target still defaults to 1600x1024"

check_short_requests_default

echo "All run_client_integration_web_local browser-dimension tests passed."
