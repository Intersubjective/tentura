#!/usr/bin/env bash
# Behavioural tests for scripts/run_client_integration_web_local.sh when the
# shared dev stack is down: docker compose must join project `tentura` (unless
# the caller chose another) so fixed container_name services (meritrank, …)
# are not recreated under a checkout-named project.
set -euo pipefail

REAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${REAL_ROOT}/scripts/run_client_integration_web_local.sh"
EXAMPLE_ENV="${REAL_ROOT}/.env.example"

[[ -f "$SCRIPT" ]] || { echo "missing $SCRIPT" >&2; exit 1; }
[[ -f "$EXAMPLE_ENV" ]] || { echo "missing $EXAMPLE_ENV" >&2; exit 1; }

fail() { echo "FAIL: $1" >&2; [[ -f "${LOG:-}" ]] && sed 's/^/  call: /' "$LOG" >&2; exit 1; }
ok() { echo "OK: $1"; }

TMP_BASE="$(mktemp -d)"
trap 'rm -rf "$TMP_BASE"' EXIT

stub() {
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"
  chmod +x "$1"
}

# run_case <name> [ENV=VALUE ...]; HEALTHY=1 skips compose (stack already up).
run_case() {
  local name="$1"; shift
  T="$TMP_BASE/$name"
  ROOT="$T/root"
  LOG="$T/calls.log"
  local BIN="$T/bin"
  mkdir -p "$ROOT/scripts" "$ROOT/hasura" "$BIN" "$T/state"
  : >"$LOG"
  cp "$SCRIPT" "$REAL_ROOT/scripts/"{hasura_apply_metadata,with_web_compiler_tmp}.sh "$ROOT/scripts/"
  cp "$REAL_ROOT/hasura/metadata.json" "$ROOT/hasura/"
  cp "$EXAMPLE_ENV" "$ROOT/.env.example"
  printf 'QA_AUTH_ENABLED=true\nQA_SIMPLE_LOGIN_MODE=true\nQA_AUTH_TOKEN=tok\n' >"$ROOT/.env"

  stub "$ROOT/scripts/run-server-local.sh" 'touch "$STATE_DIR/server_started"; exec sleep 120'
  stub "$BIN/google-chrome" 'exit 1'

  stub "$BIN/docker" '
echo "docker|cwd=$PWD|proj=${COMPOSE_PROJECT_NAME-<unset>}|args=$*" >>"$CALL_LOG"
touch "$STATE_DIR/healthy"'

  stub "$BIN/curl" '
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
    if [[ -n "$output" ]]; then printf "%s" "$body" >"$output"; else printf "%s" "$body"; fi
    printf "%b" "${write_out//\%\{http_code\}/200}"
    exit 0 ;;
  *:8080/healthz) [[ -f "$STATE_DIR/healthy" ]] ;;
  *:2080/health)
    [[ -f "$STATE_DIR/server_started" ]]
    exit $? ;;
  */_qa/integration/bootstrap) echo "{\"helperUserId\":\"u1\"}"; exit 0 ;;
  */api/v2/graphql)
    echo "{\"data\":{\"__type\":{\"name\":\"ConstellationAnchorOpInput\"},\"__schema\":{\"mutationType\":{\"fields\":[{\"name\":\"constellationAnchorsApply\"}]}},\"post\":{\"name\":\"ConstellationPost\",\"fields\":[{\"name\":\"coverThumb\"}]},\"peer\":{\"name\":\"ConstellationPeer\",\"fields\":[{\"name\":\"autoTagKinds\"}]}}}"
    exit 0 ;;
  *) exit 0 ;;
esac'

  local -a extra=()
  local a
  for a in "$@"; do
    if [[ "$a" == HEALTHY=1 ]]; then touch "$T/state/healthy"; else extra+=("$a"); fi
  done

  set +e
  env -u QA_AUTH_TOKEN -u HASURA_URL -u METADATA_FILE -u TENTURA_TEST_CLEANUP_RUN \
    -u TENTURA_WEB_E2E_UNDER_TIMEOUT ${extra[@]+"${extra[@]}"} \
    PATH="$BIN:$PATH" CALL_LOG="$LOG" STATE_DIR="$T/state" \
    timeout 45 bash "$ROOT/scripts/run_client_integration_web_local.sh" \
    >"$T/out.log" 2>&1
  RC=$?
  set -e
}

effective_project() {
  local line
  line="$(grep -m1 '^docker|' "$LOG")" || return 1
  sed -E 's/^docker\|cwd=[^|]*\|proj=([^|]*)\|.*/\1/' <<<"$line"
}

line_of() { grep -n "^$1|" "$LOG" | head -1 | cut -d: -f1 || true; }

# --- case 1: stack down, COMPOSE_PROJECT_NAME unset ---
run_case default
[[ -n "$(line_of docker)" ]] || fail "docker compose up was not run when the stack is down"
proj="$(effective_project)"
[[ "$proj" == tentura ]] \
  || fail "docker compose must run in shared project 'tentura' (got '$proj')"
ok "docker compose defaults to the shared tentura project"

# --- case 2: caller-chosen project is respected ---
run_case override COMPOSE_PROJECT_NAME=custom
[[ -n "$(line_of docker)" ]] || fail "override case: docker compose up not run"
[[ "$(effective_project)" == custom ]] \
  || fail "an existing COMPOSE_PROJECT_NAME must not be overridden (got '$(effective_project)')"
ok "existing COMPOSE_PROJECT_NAME is respected"

# --- case 3: stack already healthy — compose skipped or still tentura ---
run_case healthy HEALTHY=1
if [[ -n "$(line_of docker)" ]]; then
  [[ "$(effective_project)" == tentura ]] \
    || fail "healthy case: if compose runs it must join project 'tentura' (got '$(effective_project)')"
fi
ok "does not fight an already-healthy shared stack"

echo "All run_client_integration_web_local compose-project tests passed."