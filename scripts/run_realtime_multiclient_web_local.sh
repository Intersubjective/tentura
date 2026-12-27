#!/usr/bin/env bash
# Full-stack simultaneous-browser realtime proof.
#
# Starts one Tentura server, one Flutter web dev server, and Chromedriver. The
# Dart WebDriver test then owns three independent Chrome sessions/profiles
# (author plus two same-account helper tabs). Five
# consecutive runs are the default exit gate; set REALTIME_MULTICLIENT_RUNS=1
# and REALTIME_MULTICLIENT_NEGATIVE_PROOFS=false while iterating locally.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_DIR="$ROOT/packages/client"
CHROMEDRIVER_PORT="${CHROMEDRIVER_PORT:-4444}"
CHROMEDRIVER_DIR="$ROOT/.local/chromedriver"
WEB_PORT=8888
# Keep browser proofs on this run's compiled client via their own proxy.
export LOCAL_HTTP_PORT="${LOCAL_HTTP_PORT:-9081}"
export LOCAL_HTTPS_PORT="${LOCAL_HTTPS_PORT:-9444}"
APP_ORIGIN="https://${LOCAL_HOST:-dev.lvh.me}:$LOCAL_HTTPS_PORT"
RUNS="${REALTIME_MULTICLIENT_RUNS:-5}"
NEGATIVE_PROOFS="${REALTIME_MULTICLIENT_NEGATIVE_PROOFS:-true}"
DRIVER="${REALTIME_MULTICLIENT_DRIVER:-realtime_multiclient_web_test.dart}"
ACTOR_ECHO_ENABLED="${REALTIME_MULTICLIENT_ACTOR_ECHO_ENABLED:-true}"
SESSION_ID="${REALTIME_MULTICLIENT_SESSION_ID:-$(date +%Y%m%d-%H%M%S)}"
ARTIFACT_ROOT="${REALTIME_MULTICLIENT_ARTIFACT_ROOT:-$ROOT/reports/realtime-multiclient/$SESSION_ID}"
ARTIFACT_ROOT="$(realpath -m "$ARTIFACT_ROOT")"
SERVER_LOG="$ARTIFACT_ROOT/server.log"
WEB_LOG="$ARTIFACT_ROOT/flutter-web.log"

log() { printf '\n[realtime-multiclient] %s\n' "$*"; }
die() { echo "[realtime-multiclient] ERROR: $*" >&2; exit 1; }

[[ -f "$ROOT/.env" ]] || die "missing $ROOT/.env"
QA_AUTH_TOKEN="${QA_AUTH_TOKEN:-$(grep -E '^QA_AUTH_TOKEN=' "$ROOT/.env" | cut -d= -f2-)}"
[[ -n "$QA_AUTH_TOKEN" ]] || die "QA_AUTH_TOKEN is missing"
grep -qE '^QA_AUTH_ENABLED=true' "$ROOT/.env" || die ".env needs QA_AUTH_ENABLED=true"
grep -qE '^QA_SIMPLE_LOGIN_MODE=true' "$ROOT/.env" || die ".env needs QA_SIMPLE_LOGIN_MODE=true"
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || die "REALTIME_MULTICLIENT_RUNS must be a positive integer"
[[ "$NEGATIVE_PROOFS" == true || "$NEGATIVE_PROOFS" == false ]] \
  || die "REALTIME_MULTICLIENT_NEGATIVE_PROOFS must be true or false"
[[ "$DRIVER" == realtime_multiclient_web_test.dart \
  || "$DRIVER" == constellation_pinning_multiclient_web_test.dart \
  || "$DRIVER" == chat_read_receipt_multiclient_web_test.dart \
  || "$DRIVER" == help_offer_author_seen_multiclient_web_test.dart \
  || "$DRIVER" == field_open_unread_multiclient_web_test.dart \
  || "$DRIVER" == request_draft_recipients_web_test.dart ]] \
  || die "REALTIME_MULTICLIENT_DRIVER must be realtime_multiclient_web_test.dart, constellation_pinning_multiclient_web_test.dart, chat_read_receipt_multiclient_web_test.dart, help_offer_author_seen_multiclient_web_test.dart, field_open_unread_multiclient_web_test.dart or request_draft_recipients_web_test.dart"
[[ "$ACTOR_ECHO_ENABLED" == true || "$ACTOR_ECHO_ENABLED" == false ]] \
  || die "REALTIME_MULTICLIENT_ACTOR_ECHO_ENABLED must be true or false"
mkdir -p "$ARTIFACT_ROOT"

STARTED_SERVER=""
STARTED_CHROMEDRIVER=""
STARTED_WEB=""
STARTED_CADDY=""
cleanup() {
  [[ -n "$STARTED_CADDY" ]] && kill "$STARTED_CADDY" >/dev/null 2>&1 || true
  [[ -n "$STARTED_WEB" ]] && pkill -P "$STARTED_WEB" >/dev/null 2>&1 || true
  [[ -n "$STARTED_WEB" ]] && kill "$STARTED_WEB" >/dev/null 2>&1 || true
  [[ -n "$STARTED_CHROMEDRIVER" ]] && kill "$STARTED_CHROMEDRIVER" >/dev/null 2>&1 || true
  [[ -n "$STARTED_SERVER" ]] && pkill -P "$STARTED_SERVER" >/dev/null 2>&1 || true
  [[ -n "$STARTED_SERVER" ]] && kill "$STARTED_SERVER" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# The release proof owns its API process so its enabled attention configuration
# is captured in the artifact rather than inherited from a stale local server.
if curl -sf -m 3 http://127.0.0.1:2080/health >/dev/null 2>&1; then
  die "port 2080 already serves an API; stop it so this run can verify its QA gates"
fi

if ! curl -sf -m 3 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
  log "starting docker compose infrastructure"
  # Fixed container_name values mean worktrees must join the shared stack
  # rather than create a second compose project named after the checkout dir.
  (cd "$ROOT" && COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-tentura}" docker compose up -d)
  for _ in $(seq 1 60); do
    curl -sf -m 2 http://127.0.0.1:8080/healthz >/dev/null 2>&1 && break
    sleep 2
  done
fi
curl -sf -m 2 http://127.0.0.1:8080/healthz >/dev/null || die "Hasura did not become healthy"

log "starting Tentura server (actor_echo=$ACTOR_ECHO_ENABLED, attention shadow on)"
# Hasura reads the local dev database. Load the API target from .env too,
# rather than inheriting a test database that Hasura cannot read from.
REALTIME_ACTOR_ECHO_ENABLED="$ACTOR_ECHO_ENABLED" \
ATTENTION_V1_SHADOW_ENABLED=true \
  nohup env -u POSTGRES_HOST -u POSTGRES_PORT -u POSTGRES_DBNAME \
    "$ROOT/scripts/run-server-local.sh" >"$SERVER_LOG" 2>&1 &
STARTED_SERVER=$!
for _ in $(seq 1 90); do
  curl -sf -m 2 http://127.0.0.1:2080/health >/dev/null 2>&1 && break
  sleep 2
done
curl -sf -m 2 http://127.0.0.1:2080/health >/dev/null || die "Tentura server did not become healthy"

ACTOR_ECHO_JSON=false
[[ "$ACTOR_ECHO_ENABLED" == true ]] && ACTOR_ECHO_JSON=true
jq -n \
  --arg session_id "$SESSION_ID" \
  --arg git_revision "$(git -C "$ROOT" rev-parse HEAD)" \
  --argjson runs "$RUNS" \
  --argjson negative_proofs "$NEGATIVE_PROOFS" \
  --arg driver "$DRIVER" \
  --argjson actor_echo_enabled "$ACTOR_ECHO_JSON" \
  '{
    session_id: $session_id,
    git_revision: $git_revision,
    realtime_multiclient_driver: $driver,
    realtime_multiclient_runs: $runs,
    negative_proofs: $negative_proofs,
    client: {updates_tab: "unconditional"},
    server: {
      attention_v1_new_producers: "unconditional",
      ATTENTION_V1_SHADOW_ENABLED: true,
      REALTIME_ACTOR_ECHO_ENABLED: $actor_echo_enabled
    }
  }' >"$ARTIFACT_ROOT/release-gates.json"

SMOKE_JSON="$(curl -sf -m 15 http://127.0.0.1:2080/_qa/integration/bootstrap \
  -H "Authorization: Bearer $QA_AUTH_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"runId":"realtime-runner-smoke"}')" || die "QA bootstrap failed"
SMOKE_HELPER="$(jq -r '.helperUserId' <<<"$SMOKE_JSON")"
curl -sf -m 10 http://127.0.0.1:2080/_qa/integration/realtime-socket \
  -H "Authorization: Bearer $QA_AUTH_TOKEN" \
  -H 'Content-Type: application/json' \
  -d "{\"userId\":\"$SMOKE_HELPER\",\"action\":\"resume\"}" >/dev/null \
  || die "QA realtime route unavailable; restart a stale local server"

command -v google-chrome >/dev/null || die "google-chrome is not installed"
CHROME_MAJOR="$(google-chrome --version | grep -oE '[0-9]+' | head -1)"
CHROMEDRIVER_BIN="$CHROMEDRIVER_DIR/chromedriver"
if [[ ! -x "$CHROMEDRIVER_BIN" ]] || ! "$CHROMEDRIVER_BIN" --version | grep -q " $CHROME_MAJOR\."; then
  log "fetching Chromedriver for Chrome $CHROME_MAJOR"
  CHROME_BUILD="$(google-chrome --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"
  case "$(uname -m)" in
    aarch64 | arm64) CHROMEDRIVER_PLATFORM=linux-arm64 ;;
    *) CHROMEDRIVER_PLATFORM=linux64 ;;
  esac
  URL="$(curl -sf https://googlechromelabs.github.io/chrome-for-testing/latest-patch-versions-per-build-with-downloads.json \
    | jq -r --arg p "$CHROMEDRIVER_PLATFORM" --arg build "$CHROME_BUILD" '.builds[$build].downloads.chromedriver[] | select(.platform==$p) | .url')"
  [[ -n "$URL" && "$URL" != null ]] || die "no Chromedriver for Chrome build $CHROME_BUILD"
  mkdir -p "$CHROMEDRIVER_DIR"
  TMPZIP="$(mktemp --suffix=.zip)"
  curl -sf -o "$TMPZIP" "$URL"
  unzip -o -q -j "$TMPZIP" "chromedriver-$CHROMEDRIVER_PLATFORM/chromedriver" -d "$CHROMEDRIVER_DIR"
  rm -f "$TMPZIP"
fi
if ! curl -sf -m 2 "http://127.0.0.1:$CHROMEDRIVER_PORT/status" >/dev/null 2>&1; then
  "$CHROMEDRIVER_BIN" --port="$CHROMEDRIVER_PORT" >"$ARTIFACT_ROOT/chromedriver.log" 2>&1 &
  STARTED_CHROMEDRIVER=$!
  for _ in $(seq 1 30); do
    curl -sf -m 2 "http://127.0.0.1:$CHROMEDRIVER_PORT/status" >/dev/null 2>&1 && break
    sleep 1
  done
fi
curl -sf -m 2 "http://127.0.0.1:$CHROMEDRIVER_PORT/status" >/dev/null || die "Chromedriver did not start"

if ss -tln 2>/dev/null | grep -qE "[.:]$WEB_PORT "; then
  die "port $WEB_PORT is busy; stop the existing Flutter web server"
fi
log "starting one Flutter web dev server"
# env/local-web.env is gitignored, so fresh worktrees must generate it.
bash "$ROOT/scripts/sync-client-local-config.sh"
bash "$ROOT/scripts/resolve_local_web_config.sh" --check-only
(
  cd "$CLIENT_DIR"
  exec bash "$ROOT/scripts/with_web_compiler_tmp.sh" flutter run -d web-server \
    --profile \
    --web-hostname=127.0.0.1 \
    --web-port="$WEB_PORT" \
    --dart-define-from-file=env/local-web.env \
    --dart-define=SERVER_NAME="$APP_ORIGIN" \
    --dart-define=WS_SERVER_NAME="$APP_ORIGIN" \
    --dart-define=QA_INTEGRATION_TEST_MODE=true \
    --dart-define=QA_WEBDRIVER_SEMANTICS=true
) >"$WEB_LOG" 2>&1 &
STARTED_WEB=$!
for _ in $(seq 1 180); do
  rg -q 'is being served at|Flutter run key commands' "$WEB_LOG" && break
  sleep 1
done
rg -q 'is being served at|Flutter run key commands' "$WEB_LOG" || die "Flutter web server did not finish compiling"
curl -sf -m 2 "http://localhost:$WEB_PORT/main.dart.js" >/dev/null || die "Flutter web output is unavailable"
if ! curl -ksf -m 3 "$APP_ORIGIN/" >/dev/null 2>&1; then
  command -v caddy >/dev/null || die "Caddy is required for the HTTPS app origin"
  log "starting local Caddy HTTPS proxy"
  (cd "$ROOT" && caddy run --config Caddyfile.local) >"$ARTIFACT_ROOT/caddy.log" 2>&1 &
  STARTED_CADDY=$!
  for _ in $(seq 1 30); do
    curl -ksf -m 2 "$APP_ORIGIN/" >/dev/null 2>&1 && break
    sleep 1
  done
fi
curl -ksf -m 5 "$APP_ORIGIN/" >/dev/null || die "Caddy local origin is unavailable"

cd "$CLIENT_DIR"
for run in $(seq 1 "$RUNS"); do
  RUN_ID="realtime-$(date +%s)-$run"
  RUN_DIR="$ARTIFACT_ROOT/run-$run"
  log "run $run/$RUNS ($RUN_ID)"
  QA_AUTH_TOKEN="$QA_AUTH_TOKEN" \
  REALTIME_MULTICLIENT_RUN_ID="$RUN_ID" \
  REALTIME_MULTICLIENT_ARTIFACT_DIR="$RUN_DIR" \
    dart run "test_driver/$DRIVER"
done

jq -s '
  . as $runs |
  ([$runs[] | keys[]] | unique) as $keys |
  reduce $keys[] as $key ({};
    ($runs | map(.[$key]) | map(select(. != null)) | sort) as $samples |
    .[$key] = {
      samples_ms: $samples,
      p95_ms: $samples[((($samples | length) * 0.95 | ceil) - 1)]
    }
  )
' "$ARTIFACT_ROOT"/run-*/timings.json >"$ARTIFACT_ROOT/timings-summary.json"

if [[ "$NEGATIVE_PROOFS" == true && "$DRIVER" == realtime_multiclient_web_test.dart ]]; then
  for disabled_path in live catch_up; do
    NEGATIVE_DIR="$ARTIFACT_ROOT/negative-$disabled_path"
    log "negative proof: disabling $disabled_path convergence"
    if QA_AUTH_TOKEN="$QA_AUTH_TOKEN" \
      REALTIME_MULTICLIENT_RUN_ID="negative-$disabled_path-$(date +%s)" \
      REALTIME_MULTICLIENT_ARTIFACT_DIR="$NEGATIVE_DIR" \
      REALTIME_MULTICLIENT_DISABLE_PATH="$disabled_path" \
        dart run "test_driver/$DRIVER"; then
      die "driver unexpectedly passed with $disabled_path disabled"
    fi
    log "expected failure observed with $disabled_path disabled"
  done
fi

log "PASS: $RUNS consecutive simultaneous-client runs and negative proofs=$NEGATIVE_PROOFS"
