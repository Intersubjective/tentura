#!/usr/bin/env bash
# Run the Flutter web integration tests (packages/client/integration_test/*)
# headless against the local dev stack.
#
# Usage:
#   ./scripts/run_client_integration_web_local.sh                 # all tests
#   ./scripts/run_client_integration_web_local.sh integration_test/request_lifecycle_create_forward_inbox_test.dart
#   flutter drive does not support --plain-name; pass only the test file.
#   ./scripts/run_client_integration_web_local.sh --browser-dimension WIDTHxHEIGHT integration_test/...
#   TENTURA_WEB_E2E_WASM=1 ./scripts/run_client_integration_web_local.sh ...   # wasm build behind Caddy
#
# Two modes:
#   default  DDC debug build; Chrome opens the app on flutter drive's dev
#            server (http://localhost:8888), which proxies the API itself.
#            Caddy is not involved.
#   TENTURA_WEB_E2E_WASM=1
#            the production renderer: `flutter drive --wasm` (skwasm), opened
#            at https://dev.lvh.me:9443/ through the local Caddy
#            (Caddyfile.local with LOCAL_ROOT_SPLIT=off
#            LOCAL_FLUTTER_UPSTREAM=localhost:8888). Caddy proxies app paths to
#            the dev server on :8888, sends COOP/COEP (multi-threaded skwasm
#            needs a cross-origin isolated page) and routes /api, WebSocket
#            and /_qa paths to the backend; the app is built with
#            env/integration-web-caddy.env (SERVER_NAME/WS_SERVER_NAME =
#            https://dev.lvh.me:9443). The runner starts Caddy if nothing
#            listens on :9443 and stops it on exit; `/` is served from a page
#            it renders from web/index.html. A Caddy that is already running
#            is reused only if it serves the app (not the landing) at `/` —
#            start it with the two variables above and trust its local CA
#            (./scripts/trust-caddy-local-ca.sh). Needs `caddy` on PATH. The
#            plain dev-server path does not work for --wasm: the QA bootstrap
#            POST to /_qa/ returns 404 there.
#
# What it does (reuses whatever is already running, starts what is not):
#   1. docker compose infra (postgres, meritrank, hasura, minio) — started if down
#   2. tentura-server on :2080 — started via scripts/run-server-local.sh if down
#   3. Hasura metadata — applied after tentura-server is healthy
#   4. chromedriver on :4444 — auto-downloaded to .local/chromedriver to match
#      the installed Google Chrome major version
#   5. flutter drive -d web-server (headless Chrome) per test file
#
# Default mode: the app under test is served by Flutter's dev server on
# localhost:8888 which proxies /api/v2, /api/v1/graphql and /_qa to the backend
# (web_dev_config.yaml in packages/client). Caddy is NOT in the test data path —
# only the compose infra and tentura-server are required. See
# docs/local-integration-tests.md.
#
# Optional env knobs:
#   TENTURA_WEB_E2E_WASM=1  wasm build behind Caddy (see "Two modes" above)
#   CADDY_LOG               log of a Caddy this runner starts
#       (default /tmp/tentura-caddy-it.log)
#   TENTURA_WEB_CHROME_NO_SANDBOX=1  pass --web-browser-flag=--no-sandbox to
#       flutter drive. Needed inside Alloy's per-bead bwrap sandbox, whose
#       mounts are nosuid: Chrome's default setuid sandbox then aborts with
#       "SUID sandbox helper binary was found, but is not configured correctly".
#       Off by default; normal runs are unchanged. The leftover-Chrome cleanup
#       matches the --user-data-dir command-line pattern; the sandbox has a
#       private /tmp but shares the host's pids (no --unshare-pid), so a
#       Chrome that was already running before this runner started is still
#       recorded as pre-existing and left alone.
#
# Requirements: .env at repo root with QA_AUTH_ENABLED=true, QA_AUTH_TOKEN,
# QA_SIMPLE_LOGIN_MODE=true (see .env.example); google-chrome; docker compose.
set -euo pipefail

if [[ ${TENTURA_WEB_E2E_UNDER_TIMEOUT:-} != 1 ]]; then
  # Signal only the runner so its EXIT cleanup can finish before it exits.
  export TENTURA_WEB_E2E_UNDER_TIMEOUT=1
  exec timeout --foreground --signal=USR1 15m bash "${BASH_SOURCE[0]}" "$@"
fi
unset TENTURA_WEB_E2E_UNDER_TIMEOUT
exec {DEADLINE_LOG_FD}>&2
trap 'echo "[integration] ERROR: browser integration run exceeded the 15-minute timeout" >&"$DEADLINE_LOG_FD"; exit 124' USR1
trap 'exit 130' INT
trap 'exit 143' TERM

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_DIR="$ROOT/packages/client"
CHROMEDRIVER_PORT="${CHROMEDRIVER_PORT:-4444}"
CHROMEDRIVER_DIR="$ROOT/.local/chromedriver"
WEB_PORT=8888
SERVER_LOG="${SERVER_LOG:-/tmp/tentura-server-it.log}"
CADDY_LOG="${CADDY_LOG:-/tmp/tentura-caddy-it.log}"
WASM_MODE=0
[[ "${TENTURA_WEB_E2E_WASM:-}" == "1" ]] && WASM_MODE=1
CADDY_ORIGIN=https://dev.lvh.me:9443
CADDY_PORT=9443

log() { printf '\n[integration] %s\n' "$*"; }
die() { echo "[integration] ERROR: $*" >&2; exit 1; }

if [[ "${1:-}" == --browser-dimension || "${1:-}" == --browser-dimension=* ]]; then
  dimension_arg="$1"
  shift
  if [[ "$dimension_arg" == --browser-dimension ]]; then
    [[ $# -gt 0 ]] || die "--browser-dimension expects WIDTHxHEIGHT"
    BROWSER_DIMENSION="$1"
    shift
  else
    BROWSER_DIMENSION="${dimension_arg#*=}"
  fi
  [[ "$BROWSER_DIMENSION" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]] ||
    die "--browser-dimension expects WIDTHxHEIGHT"
fi

# An explicit wait lets Bash handle the deadline while a step is blocked.
STEP_PID=""
STEP_OUTPUT_FILE=""
run_step() {
  local status=0
  setsid "$@" <&0 &
  STEP_PID=$!
  wait "$STEP_PID" || status=$?
  STEP_PID=""
  return "$status"
}
capture_step() {
  local status=0
  run_step "$@" >"$STEP_OUTPUT_FILE" || status=$?
  STEP_OUTPUT=$(<"$STEP_OUTPUT_FILE")
  return "$status"
}
cleanup_step() {
  if [[ -n "$STEP_PID" ]]; then
    kill -KILL -- "-$STEP_PID" 2>/dev/null || kill -KILL "$STEP_PID" 2>/dev/null || true
    wait "$STEP_PID" 2>/dev/null || true
  fi
  if [[ -n "$STEP_OUTPUT_FILE" ]]; then
    rm -f -- "$STEP_OUTPUT_FILE"
  fi
}
trap cleanup_step EXIT
STEP_OUTPUT_FILE=$(mktemp)

# --- 0. env & QA token -------------------------------------------------------
ENV_FILE="$ROOT/.env"
REGEN_JWT=0
ensure_kv() {
  grep -qE "^$1=" "$ENV_FILE" || printf '%s=%s\n' "$1" "$2" >>"$ENV_FILE"
}
if [[ ! -f "$ENV_FILE" ]]; then
  [[ -f "$ROOT/.env.example" ]] || die "missing $ROOT/.env (copy .env.example)"
  cp "$ROOT/.env.example" "$ENV_FILE"
  example_pub="$(grep -E '^JWT_PUBLIC_PEM=' "$ROOT/.env.example" || true)"
  current_pub="$(grep -E '^JWT_PUBLIC_PEM=' "$ENV_FILE" || true)"
  if [[ -z "$current_pub" || "$current_pub" == "$example_pub" ]]; then
    run_step bash "$ROOT/scripts/gen-dev-jwt.sh"
    REGEN_JWT=1
  fi
  ensure_kv ENVIRONMENT dev
  ensure_kv QA_AUTH_ENABLED true
  ensure_kv QA_AUTH_TOKEN local-dev-qa-token
  ensure_kv QA_SIMPLE_LOGIN_MODE true
fi
QA_AUTH_TOKEN="${QA_AUTH_TOKEN:-$(sed -n 's/^QA_AUTH_TOKEN=//p' "$ENV_FILE")}"
[[ -n "$QA_AUTH_TOKEN" ]] || die "QA_AUTH_TOKEN not set in env or $ENV_FILE"
grep -qE '^QA_AUTH_ENABLED=true' "$ENV_FILE" || die ".env needs QA_AUTH_ENABLED=true"
grep -qE '^QA_SIMPLE_LOGIN_MODE=true' "$ENV_FILE" || die ".env needs QA_SIMPLE_LOGIN_MODE=true"

# --- 1. docker compose infra -------------------------------------------------
if ! run_step curl -sf -m 3 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
  log "starting docker compose infra (hasura not answering)"
  # Fixed container_name values mean worktrees must join the shared stack
  # rather than create a second compose project named after the checkout dir.
  run_step bash -c 'cd "$1" && exec env COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-tentura}" docker compose up -d' bash "$ROOT"
  if [[ "$REGEN_JWT" == "1" ]]; then
    run_step bash -c 'cd "$1" && exec env COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-tentura}" docker compose up -d --force-recreate hasura' bash "$ROOT"
  fi
  for _ in $(seq 1 60); do
    run_step curl -sf -m 2 http://127.0.0.1:8080/healthz >/dev/null 2>&1 && break
    run_step sleep 2
  done
  run_step curl -sf -m 2 http://127.0.0.1:8080/healthz >/dev/null || die "hasura did not become healthy"
fi
log "infra OK (hasura :8080 healthy)"

# --- 2. tentura-server -------------------------------------------------------
STARTED_SERVER=""
cleanup_server() {
  if [[ -n "$STARTED_SERVER" ]]; then
    pkill -P "$STARTED_SERVER" >/dev/null 2>&1 || true
    kill "$STARTED_SERVER" >/dev/null 2>&1 || true
  fi
}
# Preflight can exit before the browser cleanup is ready to take over.
trap 'cleanup_server; cleanup_step' EXIT
if ! run_step curl -sf -m 3 http://127.0.0.1:2080/health >/dev/null 2>&1; then
  log "starting tentura-server (log: $SERVER_LOG)"
  # Hasura reads the local dev database. Use the same target from .env for
  # the API, rather than a test database inherited from the caller. The agent
  # API (MCP and OAuth) is on: browser journeys play the user's assistant.
  nohup env -u POSTGRES_HOST -u POSTGRES_PORT -u POSTGRES_DBNAME \
    AGENT_API_ENABLED=true \
    "$ROOT/scripts/run-server-local.sh" >"$SERVER_LOG" 2>&1 &
  STARTED_SERVER=$!
  for _ in $(seq 1 60); do
    run_step curl -sf -m 2 http://127.0.0.1:2080/health >/dev/null 2>&1 && break
    run_step sleep 2
  done
  run_step curl -sf -m 2 http://127.0.0.1:2080/health >/dev/null || die "tentura-server did not come up (see $SERVER_LOG)"
fi
log "tentura-server OK (:2080)"

# Apply the checkout's metadata after startup migrations. The helper also
# refreshes Hasura's cached schema for the Tentura API.
HASURA_URL=http://127.0.0.1:8080 METADATA_FILE="$ROOT/hasura/metadata.json" \
  HASURA_METADATA_MAX_TIME=15 \
  run_step bash "$ROOT/scripts/hasura_apply_metadata.sh" || die "Hasura metadata application failed"

# /health cannot tell whether a reused server supports placement apply and the
# Field's post thumbnail and peer auto-tag selections. Check before QA bootstrap.
SCHEMA_PROBE_REQUIREMENTS=':2080/api/v2/graphql must expose ConstellationAnchorOpInput, ConstellationPost.coverThumb, and ConstellationPeer.autoTagKinds'
SCHEMA_PROBE_QUERY='{"query":"{ __type(name: \"ConstellationAnchorOpInput\") { name } post: __type(name: \"ConstellationPost\") { name fields { name } } peer: __type(name: \"ConstellationPeer\") { name fields { name } } }"}'
if ! capture_step curl -sf -m 10 http://127.0.0.1:2080/api/v2/graphql \
  -H 'Content-Type: application/json' \
  -d "$SCHEMA_PROBE_QUERY" ||
  ! jq -e '
    .data.__type.name == "ConstellationAnchorOpInput" and
    .data.post.name == "ConstellationPost" and
    any(.data.post.fields[]?; .name == "coverThumb") and
    .data.peer.name == "ConstellationPeer" and
    any(.data.peer.fields[]?; .name == "autoTagKinds")
  ' <<<"$STEP_OUTPUT" >/dev/null 2>&1; then
  if [[ -n "$STARTED_SERVER" ]]; then
    GRAPHQL_ERROR="$(jq -r 'if (.errors | type) == "array" and (.errors | length) > 0 then .errors[0].message else empty end' <<<"$STEP_OUTPUT" 2>/dev/null || true)"
    if [[ -n "$GRAPHQL_ERROR" ]]; then
      die "tentura-server started by this run failed the schema introspection probe ($SCHEMA_PROBE_REQUIREMENTS): $GRAPHQL_ERROR — this usually means a broken checkout build (stale generated DI/codegen or another runtime fault), not a foreign or merely outdated server. See $SERVER_LOG, regenerate packages/server (dart run build_runner build -d), and rerun"
    fi
    die "tentura-server started by this run does not expose the required schema ($SCHEMA_PROBE_REQUIREMENTS) — ensure this checkout is built and migrations/codegen are current (see $SERVER_LOG)"
  fi
  die "tentura-server schema is outdated or cannot be verified ($SCHEMA_PROBE_REQUIREMENTS) — this run reused a server it did not start, so do not stop it: it may belong to another checkout or person. Report it, and rerun once it serves the current build"
fi
log "tentura-server schema OK (ConstellationAnchorOpInput, ConstellationPost.coverThumb, and ConstellationPeer.autoTagKinds)"

# sanity: QA bootstrap endpoint answers (fails fast on token/env mismatch)
run_step curl -sf -m 10 http://127.0.0.1:2080/_qa/integration/bootstrap \
  -H "Authorization: Bearer $QA_AUTH_TOKEN" -H 'Content-Type: application/json' \
  -d '{"runId":"runner-smoke"}' >/dev/null || die "QA bootstrap smoke call failed (check QA_* in .env, restart server)"
log "QA bootstrap OK"

# --- 3. chromedriver ---------------------------------------------------------
command -v google-chrome >/dev/null || die "google-chrome not installed"
capture_step google-chrome --version
CHROME_VERSION="$STEP_OUTPUT"
CHROME_MAJOR="$(grep -oE '[0-9]+' <<<"$CHROME_VERSION" | head -1)"
CHROMEDRIVER_BIN="$CHROMEDRIVER_DIR/chromedriver"
if [[ ! -x "$CHROMEDRIVER_BIN" ]] || ! capture_step "$CHROMEDRIVER_BIN" --version ||
  ! grep -q " $CHROME_MAJOR\." <<<"$STEP_OUTPUT"; then
  log "fetching chromedriver for Chrome $CHROME_MAJOR"
  CHROME_BUILD="$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+' <<<"$CHROME_VERSION")"
  case "$(uname -m)" in
    aarch64 | arm64) CHROMEDRIVER_PLATFORM=linux-arm64 ;;
    *) CHROMEDRIVER_PLATFORM=linux64 ;;
  esac
  capture_step curl -sf https://googlechromelabs.github.io/chrome-for-testing/latest-patch-versions-per-build-with-downloads.json
  URL="$(jq -r --arg p "$CHROMEDRIVER_PLATFORM" --arg b "$CHROME_BUILD" '.builds[$b].downloads.chromedriver[] | select(.platform==$p) | .url' <<<"$STEP_OUTPUT")"
  [[ -n "$URL" && "$URL" != null ]] || die "no chromedriver download for Chrome build $CHROME_BUILD"
  mkdir -p "$CHROMEDRIVER_DIR"
  TMPZIP="$(mktemp --suffix=.zip)"
  run_step curl -sf -o "$TMPZIP" "$URL"
  run_step unzip -o -q -j "$TMPZIP" "chromedriver-$CHROMEDRIVER_PLATFORM/chromedriver" -d "$CHROMEDRIVER_DIR"
  rm -f "$TMPZIP"
  capture_step "$CHROMEDRIVER_BIN" --version
fi
log "chromedriver: ${STEP_OUTPUT%%$'\n'*}"

CHROME_SCOPED_PATTERN='--user-data-dir=/tmp/\.org\.chromium\.Chromium\.scoped_dir'
# Browsers alive before this run: cleanup must never touch someone else's.
PREEXISTING_CHROME="$(pgrep -f -- "$CHROME_SCOPED_PATTERN" 2>/dev/null | sort -u || true)"

# `flutter drive` leaves its Chrome running whenever a target fails or times out,
# and SIGTERM to chromedriver does not reap those sessions. Orphaned browsers get
# reparented to init and survive indefinitely — each holding ~1 GiB of RSS plus a
# ~500 MiB --user-data-dir under /tmp, which is tmpfs, i.e. RAM. Nine such
# instances (oldest 6 days) once cost ~9 GiB on a dev box. Reap them explicitly.
reap_leaked_browsers() {
  local now leaked
  now="$(pgrep -f -- "$CHROME_SCOPED_PATTERN" 2>/dev/null | sort -u || true)"
  leaked="$(comm -13 <(printf '%s\n' "$PREEXISTING_CHROME") <(printf '%s\n' "$now") 2>/dev/null || true)"
  [[ -z "${leaked//[[:space:]]/}" ]] && return 0
  # shellcheck disable=SC2086
  kill $leaked >/dev/null 2>&1 || true
  sleep 2
  # shellcheck disable=SC2086
  kill -9 $leaked >/dev/null 2>&1 || true
}

STARTED_CADDY=""
STARTED_CHROMEDRIVER=""
DEBUG_ENTRYPOINT=""
cleanup() {
  if [[ -n "$STARTED_CADDY" ]]; then
    kill "$STARTED_CADDY" >/dev/null 2>&1 || true
    wait "$STARTED_CADDY" 2>/dev/null || true
  fi
  if [[ -n "$STARTED_CHROMEDRIVER" ]]; then
    kill -- "-$STARTED_CHROMEDRIVER" 2>/dev/null || kill "$STARTED_CHROMEDRIVER" 2>/dev/null || true
  fi
  reap_leaked_browsers
  cleanup_server
  cleanup_step
  if [[ -n "$DEBUG_ENTRYPOINT" ]]; then
    rm -f -- "$DEBUG_ENTRYPOINT"
  fi
}
trap cleanup EXIT

if ! run_step curl -sf -m 2 "http://127.0.0.1:$CHROMEDRIVER_PORT/status" >/dev/null 2>&1; then
  # setsid makes the driver's PID its process group ID for cleanup.
  setsid "$CHROMEDRIVER_BIN" --port="$CHROMEDRIVER_PORT" >/tmp/tentura-chromedriver.log 2>&1 &
  STARTED_CHROMEDRIVER=$!
  run_step sleep 2
fi

# --- 4. choose the web port -------------------------------------------------
DEFINES_FILE=env/integration-web.env
MODE_FLAGS=()
if capture_step ss -tln 2>/dev/null && grep -qE "[.:]$WEB_PORT " <<<"$STEP_OUTPUT"; then
  # Caddy needs its configured upstream. Direct DDC runs can coexist with
  # a local dev server as long as the API proxy stays on the app's origin.
  [[ "$WASM_MODE" == 0 ]] || die "port $WEB_PORT busy — Caddy needs its configured Flutter upstream"
  capture_step python3 -c '
import socket
with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    print(listener.getsockname()[1])'
  WEB_PORT="$STEP_OUTPUT"
  MODE_FLAGS+=("--web-port=$WEB_PORT" "--dart-define=SERVER_NAME=http://localhost:$WEB_PORT")
fi

# --- 4b. wasm mode: Caddy HTTPS origin ----------------------------------------
if [[ "$WASM_MODE" == "1" ]]; then
  DEFINES_FILE=env/integration-web-caddy.env
  MODE_FLAGS+=(--wasm "--web-launch-url=$CADDY_ORIGIN/")
  [[ -f "$CLIENT_DIR/$DEFINES_FILE" ]] || die "missing $CLIENT_DIR/$DEFINES_FILE"
  command -v caddy >/dev/null || die "TENTURA_WEB_E2E_WASM=1 needs caddy on PATH"
  if ! capture_step ss -tln 2>/dev/null || ! grep -qE "[.:]$CADDY_PORT " <<<"$STEP_OUTPUT"; then
    # With LOCAL_ROOT_SPLIT=off Caddy serves `/` itself from LOCAL_APP_ROOT
    # (every other app path goes to the dev server). Render that page from
    # web/index.html so the run does not depend on a stale build/web.
    CADDY_APP_ROOT="$CLIENT_DIR/build/integration-web-caddy"
    mkdir -p "$CADDY_APP_ROOT"
    sed 's|\$FLUTTER_BASE_HREF|/|' "$CLIENT_DIR/web/index.html" >"$CADDY_APP_ROOT/index.html"
    log "starting Caddy on :$CADDY_PORT (log: $CADDY_LOG)"
    # Caddy can issue a leaf before its background task renews an expired
    # intermediate, leaving the new leaf already expired. For this test host,
    # sign with the same trusted local root directly, without changing trust.
    (
      cd "$ROOT"
      LOCAL_TLS_INTERNAL_OPTIONS=sign_with_root \
        LOCAL_ROOT_SPLIT=off LOCAL_FLUTTER_UPSTREAM=localhost:$WEB_PORT \
        LOCAL_APP_ROOT="$CADDY_APP_ROOT" exec caddy run --config Caddyfile.local
    ) >"$CADDY_LOG" 2>&1 &
    STARTED_CADDY=$!
    for _ in $(seq 1 30); do
      capture_step ss -tln 2>/dev/null && grep -qE "[.:]$CADDY_PORT " <<<"$STEP_OUTPUT" && break
      kill -0 "$STARTED_CADDY" 2>/dev/null || die "Caddy exited (see $CADDY_LOG)"
      run_step sleep 1
    done
  else
    log "reusing the Caddy already on :$CADDY_PORT (it must run with LOCAL_ROOT_SPLIT=off LOCAL_FLUTTER_UPSTREAM=localhost:$WEB_PORT)"
  fi
  # Before flutter drive runs, `/` is the only app path that answers: it must
  # be the app page (not the landing, i.e. root split off) with COOP/COEP.
  # Verify against the runner-started Caddy's local CA without installing it
  # system-wide (which requires sudo). Reused servers use normal curl trust.
  caddy_ca_args=()
  caddy_root="${XDG_DATA_HOME:-$HOME/.local/share}/caddy/pki/authorities/local/root.crt"
  if [[ -n "$STARTED_CADDY" && -r "$caddy_root" ]]; then
    caddy_ca_args=(--cacert "$caddy_root")
  fi
  root_ok=0
  for _ in $(seq 1 15); do
    if capture_step bash -c 'exec curl "$@" 2>&1' bash -sS -m 5 -D - "${caddy_ca_args[@]}" "$CADDY_ORIGIN/"; then
      root_ok=1
      break
    fi
    run_step sleep 1
  done
  root_page="$STEP_OUTPUT"
  [[ "$root_ok" == "1" ]] || die "cannot fetch $CADDY_ORIGIN/ ($(printf '%s' "$root_page" | tail -1)); is Caddy's local CA trusted? (./scripts/trust-caddy-local-ca.sh)"
  grep -q 'flutter_bootstrap.js' <<<"$root_page" \
    || die "$CADDY_ORIGIN/ does not serve the app page (landing root split on, or no index.html under its LOCAL_APP_ROOT?) — restart Caddy with LOCAL_ROOT_SPLIT=off LOCAL_FLUTTER_UPSTREAM=localhost:$WEB_PORT, or stop it and let this runner start one"
  grep -qi '^cross-origin-embedder-policy:' <<<"$root_page" \
    || die "$CADDY_ORIGIN/ sends no Cross-Origin-Embedder-Policy; skwasm would run single-threaded"
  log "Caddy OK ($CADDY_ORIGIN, app at /, COOP/COEP)"
fi

# --- 5. run the tests --------------------------------------------------------
DRIVE_EXTRA_ARGS=()
if [[ $# -gt 0 ]]; then
  TARGETS=()
  for arg in "$@"; do
    case "$arg" in
      integration_test/*_test.dart)
        TARGETS+=("$arg")
        ;;
      *)
        DRIVE_EXTRA_ARGS+=("$arg")
        ;;
    esac
  done
  if [[ ${#TARGETS[@]} -eq 0 ]]; then
    die "expected at least one integration_test/*_test.dart target (args: $*)"
  fi
  for arg in "${DRIVE_EXTRA_ARGS[@]}"; do
    case "$arg" in
      --plain-name|--plain-name=*|--name|--name=*| -N | -N*)
        die "flutter drive does not support test-name filters ($arg); run the whole integration_test/*_test.dart file"
        ;;
    esac
  done
else
  TARGETS=()
  # Profile-only benchmark runs via run_client_profile_web_bench_local.sh.
  while IFS= read -r f; do TARGETS+=("${f#"$CLIENT_DIR"/}"); done \
    < <(find "$CLIENT_DIR/integration_test" -maxdepth 1 -name '*_test.dart' \
      ! -name 'constellation_profile_web_bench_test.dart' | sort)
fi

DRIVE_BROWSER_FLAGS=()
if [[ "${TENTURA_WEB_CHROME_NO_SANDBOX:-}" == "1" ]]; then
  DRIVE_BROWSER_FLAGS+=(--web-browser-flag=--no-sandbox)
fi

if [[ "$WASM_MODE" == "1" ]]; then
  log "mode: --wasm (skwasm) via Caddy $CADDY_ORIGIN/, defines $DEFINES_FILE"
else
  log "mode: DDC debug on the dev server http://localhost:$WEB_PORT/, defines $DEFINES_FILE"
fi

cd "$CLIENT_DIR"
# SIGKILL skips the EXIT trap, so sweep the debug entrypoints of killed runs.
# A run holds a lock on its own entrypoint for as long as it (or its
# flutter drive) is alive. The directory lock covers the sweep and the gap
# between creating an entrypoint and locking it.
exec {CLIENT_LOCK_FD}<"$CLIENT_DIR"
run_step flock "$CLIENT_LOCK_FD"
for leftover in "$CLIENT_DIR"/tentura_web_e2e_*.dart; do
  [[ -f "$leftover" ]] || continue
  flock --nonblock --conflict-exit-code 0 "$leftover" rm -f -- "$leftover"
done
flock --unlock "$CLIENT_LOCK_FD"
FAILED=()
for target in "${TARGETS[@]}"; do
  browser_dimension="${BROWSER_DIMENSION:-1600x1024}"
  # Phone journeys get a phone window. WidgetTester.setSurfaceSize is not a
  # valid substitute on Flutter Web: it constrains the render surface while
  # MediaQuery retains the real browser viewport, producing an impossible
  # mixed window class/layout.
  if [[ -z "${BROWSER_DIMENSION:-}" ]]; then
    case "$target" in
      # Assert compact-only surfaces (nested routes, the Discussion tab, the
      # Post details sheet); a wide window shows side panes instead.
      integration_test/request_threads_navigation_test.dart | \
      integration_test/request_detail_back_navigation_web_test.dart | \
      integration_test/fact_post_pin_copy_archive_test.dart)
        browser_dimension="390x844" ;;
      # Pin the content viewport, not the outer window: browser chrome
      # height varies and affects the sheet bounds through MediaQuery.
      # The Field journeys below reuse that suite's fixture, whose
      # _initializeBrowserTests requires the same 375x667 viewport.
      integration_test/constellation_sheet_frames_web_test.dart | \
      integration_test/constellation_preview_actions_web_test.dart | \
      integration_test/constellation_person_panel_shared_work_web_test.dart | \
      integration_test/post_chat_message_link_test.dart)
        browser_dimension="375x667@1" ;;
      # The short Requests journey also asserts the exact content viewport.
      integration_test/requests_short_viewport_web_test.dart)
        browser_dimension="667x375@1" ;;
      # These journeys need a 375x667 app viewport. Local headless Chrome
      # uses 143 px of the outer window for browser chrome.
      integration_test/constellation_add_person_gestures_test.dart | \
      integration_test/constellation_tag_hull_drag_test.dart | \
      integration_test/constellation_placeholder_invite_banner_phone_test.dart | \
      integration_test/constellation_placeholder_joined_cards_phone_test.dart | \
      integration_test/constellation_placeholder_map_accessibility_phone_test.dart | \
      integration_test/constellation_placeholder_tag_focus_phone_test.dart | \
      integration_test/constellation_trust_chain_edges_phone_test.dart | \
      integration_test/request_lifecycle_create_forward_inbox_test.dart | \
      integration_test/fact_history_phone_web_test.dart | \
      integration_test/fact_pick_from_available_test.dart | \
      integration_test/fact_quote_photo_album_test.dart | \
      integration_test/post_bud_invite_phone_web_test.dart | \
      integration_test/request_overview_order_phone_web_test.dart)
        browser_dimension="375x810" ;;
    esac
  fi
  fixture_defines=()
  if [[ "$target" == integration_test/constellation_placeholder_joined_cards_phone_test.dart ]]; then
    QA_AUTH_TOKEN="$QA_AUTH_TOKEN" capture_step bash "$CLIENT_DIR/integration_test/support/seed_joined_phone_fixture.sh" ||
      die "joined-card fixture setup failed"
    fixture_defines+=(--dart-define="QA_JOINED_PHONE_OWNER=$STEP_OUTPUT")
  fi
  if [[ "$target" == integration_test/statement_search_management_test.dart ]]; then
    QA_AUTH_TOKEN="$QA_AUTH_TOKEN" capture_step bash "$CLIENT_DIR/integration_test/support/seed_settled_statement_fixture.sh" ||
      die "settled-statement fixture setup failed"
    fixture_defines+=(--dart-define="QA_SETTLED_STATEMENT_PAIR=$STEP_OUTPUT")
  fi
  driver=test_driver/integration_test.dart
  case "$target" in
    integration_test/tentura_text_prompt_multiline_web_test.dart)
      driver=test_driver/tentura_text_prompt_multiline_web.dart ;;
    integration_test/constellation_sheet_frames_web_test.dart)
      driver=test_driver/constellation_sheet_frames_web.dart ;;
  esac
  drive_target="$target"
  build_mode=()
  if [[ "$WASM_MODE" == "0" ]]; then
    # Flutter's debug web compiler uses the target's parent as a virtual
    # source root. Point it at the client root so both integration_test/
    # and test/ (including relative imports between them) are visible.
    relative_target=$(realpath -m --relative-to="$CLIENT_DIR" -- "$target")
    target_uri=$(jq -nr --arg path "$relative_target" '$path | split("/") | map(@uri) | join("/")')
    # mktemp can use uppercase letters, which Dart's file_names lint rejects
    # if the analyzer scans the client while flutter drive is running.
    suffix=$(od -An -N16 -tx1 /dev/urandom | tr -d '[:space:]')
    debug_entrypoint="$CLIENT_DIR/tentura_web_e2e_${suffix}.dart"
    # Register before creating so the EXIT trap removes it on any exit path.
    DEBUG_ENTRYPOINT="$debug_entrypoint"
    run_step flock "$CLIENT_LOCK_FD"
    (umask 077; set -o noclobber; printf "export '%s' show main;\n" "$target_uri" >"$debug_entrypoint")
    exec {ENTRYPOINT_LOCK_FD}<"$debug_entrypoint"
    flock "$ENTRYPOINT_LOCK_FD"
    flock --unlock "$CLIENT_LOCK_FD"
    drive_target="${DEBUG_ENTRYPOINT##*/}"
  else
    case "$target" in
      integration_test/sheet_pilot_interaction_web_test.dart | \
      integration_test/constellation_sheet_frames_web_test.dart)
        build_mode+=(--profile) ;;
    esac
  fi
  log "=== flutter drive: $target (browser $browser_dimension)"
  if run_step bash "$ROOT/scripts/with_web_compiler_tmp.sh" flutter drive \
    "${build_mode[@]}" \
    ${MODE_FLAGS[@]+"${MODE_FLAGS[@]}"} \
    --driver="$driver" \
    --target="$drive_target" \
    -d web-server \
    --browser-name=chrome \
    ${DRIVE_BROWSER_FLAGS[@]+"${DRIVE_BROWSER_FLAGS[@]}"} \
    --browser-dimension="$browser_dimension" \
    --dart-define-from-file="$DEFINES_FILE" \
    --dart-define=QA_AUTH_TOKEN="$QA_AUTH_TOKEN" \
    --dart-define=QA_INTEGRATION_TEST_MODE=true \
    "${fixture_defines[@]}" \
    ${DRIVE_EXTRA_ARGS[@]+"${DRIVE_EXTRA_ARGS[@]}"}; then
    log "PASS: $target"
  else
    log "FAIL: $target"
    FAILED+=("$target")
  fi
  if [[ -n "$DEBUG_ENTRYPOINT" ]]; then
    rm -f -- "$DEBUG_ENTRYPOINT"
    DEBUG_ENTRYPOINT=""
    exec {ENTRYPOINT_LOCK_FD}<&-
  fi
done

if [[ ${#FAILED[@]} -gt 0 ]]; then
  log "FAILED: ${FAILED[*]}"
  exit 1
fi
log "all ${#TARGETS[@]} integration test file(s) passed"
