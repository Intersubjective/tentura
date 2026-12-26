#!/usr/bin/env bash
# Behavioural tests for scripts/run_client_integration_web_local.sh when the
# repo root has .env.example but no gitignored .env (fresh worktree). The
# runner must bootstrap .env and continue into the stack-prep path (past the
# missing-file and QA .env checks), without clobbering an existing .env.
#
# Downstream services are stubbed only through the QA bootstrap smoke call —
# the first reliable continuation point after env validation.
set -euo pipefail

REAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${REAL_ROOT}/scripts/run_client_integration_web_local.sh"
EXAMPLE_ENV="${REAL_ROOT}/.env.example"

[[ -f "$SCRIPT" ]] || { echo "missing $SCRIPT" >&2; exit 1; }
[[ -f "$EXAMPLE_ENV" ]] || { echo "missing $EXAMPLE_ENV" >&2; exit 1; }

fail() { echo "FAIL: $1" >&2; [[ -f "${OUT:-}" ]] && sed 's/^/  out: /' "$OUT" >&2; exit 1; }
ok() { echo "OK: $1"; }

TMP_BASE="$(mktemp -d)"
trap 'rm -rf "$TMP_BASE"' EXIT

stub() {
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"
  chmod +x "$1"
}

# run_case <name> [WITH_ENV=1]
run_case() {
  local name="$1"
  local with_env="${2:-}"

  T="$TMP_BASE/$name"
  ROOT="$T/root"
  OUT="$T/out.log"
  local BIN="$T/bin"
  mkdir -p "$ROOT/scripts" "$BIN"
  cp "$SCRIPT" "$REAL_ROOT/scripts/hasura_apply_metadata.sh" "$ROOT/scripts/"
  mkdir -p "$ROOT/hasura"
  cp "$REAL_ROOT/hasura/metadata.json" "$ROOT/hasura/"
  cp "${REAL_ROOT}/scripts/gen-dev-jwt.sh" "$ROOT/scripts/"
  cp "$EXAMPLE_ENV" "$ROOT/.env.example"

  if [[ "$with_env" == WITH_ENV=1 ]]; then
    cat >"$ROOT/.env" <<'EOF'
# preseeded marker
QA_AUTH_ENABLED=true
QA_SIMPLE_LOGIN_MODE=true
QA_AUTH_TOKEN=preseeded
EOF
  elif [[ "$with_env" == ENV_WITHOUT_TOKEN ]]; then
    printf 'QA_AUTH_ENABLED=true\nQA_SIMPLE_LOGIN_MODE=true\n' >"$ROOT/.env"
  fi

  stub "$ROOT/scripts/run-server-local.sh" '
if [[ -v POSTGRES_HOST || -v POSTGRES_PORT || -v POSTGRES_DBNAME ]]; then
  echo inherited >"$SCRATCH_ROOT/server-target"
else
  echo dotenv >"$SCRATCH_ROOT/server-target"
fi'
  # This harness stops at preflight; never run the real browser or download a driver.
  stub "$BIN/google-chrome" 'exit 1'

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
    if [[ -n "$output" ]]; then
      printf "%s" "$body" >"$output"
    else
      printf "%s" "$body"
    fi
    printf "%b" "${write_out//\%\{http_code\}/200}"
    exit 0
    ;;
  *:8080/healthz) exit 0 ;;
  *:2080/health)
    [[ "$START_SERVER" != WITH_ENV=1 || -s "$SCRATCH_ROOT/server-target" ]]
    exit $? ;;
  */_qa/integration/bootstrap)
    example_pub="$(grep -E "^JWT_PUBLIC_PEM=" "$SCRATCH_ROOT/.env.example" | cut -d= -f2-)"
    current_pub="$(grep -E "^JWT_PUBLIC_PEM=" "$SCRATCH_ROOT/.env" | cut -d= -f2-)"
    [[ "$current_pub" == "$example_pub" ]] && exit 22
    exit 0
    ;;
  */api/v2/graphql) echo "{\"data\":{\"__type\":{\"name\":\"ConstellationAnchorOpInput\"},\"__schema\":{\"mutationType\":{\"fields\":[{\"name\":\"constellationAnchorsApply\"}]}},\"post\":{\"name\":\"ConstellationPost\",\"fields\":[{\"name\":\"coverThumb\"}]},\"peer\":{\"name\":\"ConstellationPeer\",\"fields\":[{\"name\":\"autoTagKinds\"}]}}}"; exit 0 ;;
  *) exit 0 ;;
esac'

  set +e
  env -u QA_AUTH_TOKEN -u HASURA_URL -u METADATA_FILE -u TENTURA_TEST_CLEANUP_RUN \
    POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_DBNAME=ambient_test_db \
    PATH="$BIN:$PATH" SCRATCH_ROOT="$ROOT" START_SERVER="$with_env" \
    timeout 45 bash "$ROOT/scripts/run_client_integration_web_local.sh" \
    >"$OUT" 2>&1
  RC=$?
  set -e
}

assert_past_env_bootstrap() {
  if grep -qE 'missing .*/\.env \(copy \.env\.example\)' "$OUT"; then
    fail "must not die on missing .env when .env.example is present"
  fi
  grep -q 'QA bootstrap OK' "$OUT" \
    || fail "runner must reach the QA bootstrap smoke checkpoint after env validation (rc=$RC)"
  if grep -qE 'QA bootstrap smoke call failed' "$OUT"; then
    fail "QA bootstrap smoke must succeed, not fail"
  fi
}

assert_jwt_initialized() {
  local example_pub current_pub
  example_pub="$(grep -E '^JWT_PUBLIC_PEM=' "$ROOT/.env.example" | cut -d= -f2-)"
  current_pub="$(grep -E '^JWT_PUBLIC_PEM=' "$ROOT/.env" | cut -d= -f2-)"
  [[ -n "$current_pub" && "$current_pub" != "$example_pub" ]] \
    || fail "fresh bootstrap must replace placeholder JWT keys (without echoing key material)"
}

assert_qa_defaults() {
  grep -qE '^ENVIRONMENT=dev$' "$ROOT/.env" || fail "fresh bootstrap must set ENVIRONMENT=dev"
  grep -qE '^QA_AUTH_ENABLED=true$' "$ROOT/.env" || fail "fresh bootstrap must set QA_AUTH_ENABLED=true"
  grep -qE '^QA_SIMPLE_LOGIN_MODE=true$' "$ROOT/.env" \
    || fail "fresh bootstrap must set QA_SIMPLE_LOGIN_MODE=true"
  grep -qE '^QA_AUTH_TOKEN=local-dev-qa-token$' "$ROOT/.env" \
    || fail "fresh bootstrap must set QA_AUTH_TOKEN=local-dev-qa-token"
}

# --- case 1: fresh worktree (only .env.example) ------------------------------
run_case fresh_worktree
assert_past_env_bootstrap
[[ -f "$ROOT/.env" ]] || fail "expected .env to exist after bootstrap"
grep -q '^POSTGRES_PASSWORD=password' "$ROOT/.env" \
  || fail ".env must retain content from .env.example after bootstrap"
assert_jwt_initialized
assert_qa_defaults
ok "bootstraps .env from .env.example and continues past env validation"

# --- case 2: existing .env is left intact ------------------------------------
run_case keeps_existing WITH_ENV=1
assert_past_env_bootstrap
grep -q '^# preseeded marker$' "$ROOT/.env" \
  || fail "existing .env contents must be preserved"
grep -q '^QA_AUTH_TOKEN=preseeded$' "$ROOT/.env" \
  || fail "must not replace an existing .env when bootstrapping"
ok "does not clobber a pre-existing .env and still reaches QA bootstrap"

grep -qx dotenv "$ROOT/server-target" \
  || fail "runner-started API must load the database target from .env, not ambient test overrides"
ok "runner-started API uses the local database target shared with Hasura"

# --- case 3: existing .env without a QA token --------------------------------
run_case no_token ENV_WITHOUT_TOKEN
[[ "$RC" == 1 ]] || fail "must exit 1 when QA_AUTH_TOKEN is missing (rc=$RC)"
grep -qF "[integration] ERROR: QA_AUTH_TOKEN not set in env or $ROOT/.env" "$OUT" \
  || fail "must say that QA_AUTH_TOKEN is missing"
ok "reports a missing QA_AUTH_TOKEN instead of exiting silently"

# --- leftover debug entrypoints ----------------------------------------------
# A DDC run writes packages/client/tentura_web_e2e_<suffix>.dart for flutter
# drive. SIGKILL skips the EXIT trap, and the leftover later breaks the package
# analyzer. These cases drive the runner all the way to a stubbed `flutter drive`
# and produce leftovers by really killing a run.
REAL_PGREP="$(command -v pgrep)"
RUN_PIDS=()

# Parents come before children.
process_tree() {
  local child
  echo "$1"
  for child in $(ps -eo pid=,ppid= | awk -v parent="$1" '$2 == parent { print $1 }'); do
    process_tree "$child"
  done
}

# SIGKILL a whole run. Stop it first so no parent can react to a dying child.
kill_run() {
  local pids pid
  pids="$(process_tree "$1")"
  for pid in $pids; do kill -STOP "$pid" 2>/dev/null || true; done
  for pid in $pids; do kill -KILL "$pid" 2>/dev/null || true; done
  wait "$1" 2>/dev/null || true
  for pid in $pids; do
    for _ in $(seq 1 100); do
      [[ "$(ps -o stat= -p "$pid" 2>/dev/null)" == [!Z]* ]] || break
      sleep 0.05
    done
  done
}

stop_runs() {
  local pid
  for pid in ${RUN_PIDS[@]+"${RUN_PIDS[@]}"}; do
    kill -0 "$pid" 2>/dev/null && kill_run "$pid"
  done
  RUN_PIDS=()
}
trap 'stop_runs; rm -rf "$TMP_BASE"' EXIT

# make_checkout <name>: a scratch checkout in which a whole run succeeds.
make_checkout() {
  T="$TMP_BASE/$1"
  ROOT="$T/root"
  CLIENT="$ROOT/packages/client"
  BIN="$T/bin"
  OUT="$T/out.log"
  mkdir -p "$ROOT/scripts" "$ROOT/hasura" "$CLIENT/env" "$CLIENT/web" "$BIN"
  cp "$SCRIPT" "$REAL_ROOT/scripts/"{hasura_apply_metadata,with_web_compiler_tmp}.sh "$ROOT/scripts/"
  cp "$REAL_ROOT/hasura/metadata.json" "$ROOT/hasura/"
  printf 'QA_AUTH_ENABLED=true\nQA_SIMPLE_LOGIN_MODE=true\nQA_AUTH_TOKEN=tok\n' >"$ROOT/.env"
  : >"$CLIENT/env/integration-web-caddy.env"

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
    printf "%b" "${write_out//\%\{http_code\}/200}" ;;
  */api/v2/graphql) echo "{\"data\":{\"__type\":{\"name\":\"ConstellationAnchorOpInput\"},\"post\":{\"name\":\"ConstellationPost\",\"fields\":[{\"name\":\"coverThumb\"}]},\"peer\":{\"name\":\"ConstellationPeer\",\"fields\":[{\"name\":\"autoTagKinds\"}]}}}" ;;
  https://dev.lvh.me:9443/) printf "cross-origin-embedder-policy: require-corp\n\nflutter_bootstrap.js\n" ;;
esac
exit 0'

  # Records which entrypoints exist when the drive starts. With BLOCK=1 the run
  # stays alive until the harness releases it.
  stub "$BIN/flutter" '
target=""
for arg in "$@"; do
  case "$arg" in --target=*) target="${arg#--target=}" ;; esac
done
ls -1 tentura_web_e2e_*.dart >"$RUN_DIR/seen_at_drive" 2>/dev/null
echo "$target" >"$RUN_DIR/target"
: >"$RUN_DIR/driving"
if [[ "${BLOCK:-}" == 1 ]]; then
  for _ in $(seq 1 600); do
    [[ -e "$RUN_DIR/release" ]] && break
    sleep 0.05
  done
fi
[[ -f "$target" ]]  || [[ "$target" == integration_test/* ]]'

  stub "$BIN/docker" 'exit 0'
  stub "$BIN/caddy" 'exit 0'
  stub "$BIN/google-chrome" 'echo "Google Chrome 120.0.1.2"'
  stub "$ROOT/.local/chromedriver/chromedriver" 'echo "ChromeDriver 120.0.1.2"'
  stub "$BIN/ss" '[[ "$TENTURA_WEB_E2E_WASM" == 1 ]] && echo "LISTEN 0 4096 *:9443 *:*"
exit 0'
  # The runner kills new Chrome processes: never let it see the host browsers.
  stub "$BIN/pgrep" "case \"\$*\" in *scoped_dir*) exit 1 ;; esac
exec '$REAL_PGREP' \"\$@\""
  stub "$BIN/pkill" 'exit 0'
}

# start_run <run name> [BLOCK] [WASM]: sets RUN_DIR and RUN_PID.
start_run() {
  RUN_DIR="$T/$1"
  mkdir -p "$RUN_DIR"
  (
    cd "$ROOT"
    exec env -u QA_AUTH_TOKEN -u HASURA_URL -u METADATA_FILE -u TENTURA_WEB_E2E_UNDER_TIMEOUT \
      PATH="$BIN:$PATH" TMPDIR="$T" RUN_DIR="$RUN_DIR" BLOCK="${2:-0}" \
      TENTURA_WEB_E2E_WASM="${3:-0}" \
      timeout 45 ./scripts/run_client_integration_web_local.sh integration_test/probe_test.dart
  ) >"$RUN_DIR/out.log" 2>&1 &
  RUN_PID=$!
  RUN_PIDS+=("$RUN_PID")
  OUT="$RUN_DIR/out.log"
}

wait_until_driving() {
  for _ in $(seq 1 400); do
    [[ -e "$RUN_DIR/driving" ]] && return 0
    kill -0 "$RUN_PID" 2>/dev/null || break
    sleep 0.05
  done
  fail "fixture: the run never reached flutter drive"
}

finish_run() {
  local rc=0
  wait "$RUN_PID" || rc=$?
  [[ "$rc" == 0 ]] || fail "the run must succeed (rc=$rc)"
}

entrypoint_of() { cat "$RUN_DIR/target"; }

# Sets LEFTOVER to the entrypoint a SIGKILLed run left behind.
leave_killed_run_behind() {
  start_run "$1" 1
  wait_until_driving
  LEFTOVER="$(entrypoint_of)"
  kill_run "$RUN_PID"
  [[ "$LEFTOVER" == tentura_web_e2e_*.dart && -f "$CLIENT/$LEFTOVER" ]] \
    || fail "fixture: a SIGKILLed run must leave its entrypoint behind"
}

seen_at_drive() { grep -Fxq "$1" "$RUN_DIR/seen_at_drive"; }

assert_no_entrypoints() {
  local left
  left="$(cd "$CLIENT" && ls -1 tentura_web_e2e_*.dart 2>/dev/null || true)"
  [[ -z "$left" ]] || fail "$1: ${left//$'\n'/ }"
}

case_removes_leftovers_of_killed_runs() {
  make_checkout killed_run
  leave_killed_run_behind killed
  local killed="$LEFTOVER"
  # Ownerless, like a leftover of an earlier runner version.
  local older=tentura_web_e2e_208ec145b2d99d483e1a978063837c87.dart
  echo "export 'integration_test/gone_test.dart' show main;" >"$CLIENT/$older"
  echo '// unrelated' >"$CLIENT/tentura_web_notes.dart"

  start_run next
  finish_run
  ! seen_at_drive "$killed" \
    || fail "the killed run's entrypoint must be gone before the next run drives its target"
  ! seen_at_drive "$older" \
    || fail "an older ownerless entrypoint must be gone before the next run drives its target"
  assert_no_entrypoints "no entrypoint may remain after the next run"
  [[ -f "$CLIENT/tentura_web_notes.dart" ]] || fail "only tentura_web_e2e_*.dart may be removed"
  ok "removes the entrypoints of killed runs before starting its own target"
}

case_keeps_entrypoint_of_live_run() {
  make_checkout live_run
  start_run live 1
  wait_until_driving
  local live_pid="$RUN_PID" live_dir="$RUN_DIR" live
  live="$(entrypoint_of)"
  leave_killed_run_behind killed
  local killed="$LEFTOVER"

  start_run next
  finish_run
  seen_at_drive "$live" && [[ -f "$CLIENT/$live" ]] \
    || fail "the entrypoint of a run that is still alive must not be removed"
  ! seen_at_drive "$killed" && [[ ! -f "$CLIENT/$killed" ]] \
    || fail "a killed run's entrypoint must be removed even while another run is alive"

  RUN_PID="$live_pid" RUN_DIR="$live_dir" OUT="$live_dir/out.log"
  : >"$RUN_DIR/release"
  finish_run
  assert_no_entrypoints "each finished run must still remove its own entrypoint"
  ok "keeps a live run's entrypoint while removing a killed run's"
}

case_wasm_run_removes_leftovers() {
  make_checkout wasm_after_killed_run
  leave_killed_run_behind killed
  start_run wasm 0 1
  finish_run
  ! seen_at_drive "$LEFTOVER" && [[ ! -f "$CLIENT/$LEFTOVER" ]] \
    || fail "a wasm run must also remove a killed run's entrypoint before driving"
  ok "a wasm run removes the entrypoint of a killed run"
}

leftover_failures=0
for leftover_case in \
  case_removes_leftovers_of_killed_runs \
  case_keeps_entrypoint_of_live_run \
  case_wasm_run_removes_leftovers; do
  # Not in an `||` list: that would switch errexit off inside the case.
  set +e
  (
    set -e
    RUN_PIDS=()
    trap stop_runs EXIT
    "$leftover_case"
  )
  [[ $? == 0 ]] || leftover_failures=$((leftover_failures + 1))
  set -e
done
[[ "$leftover_failures" == 0 ]] || exit 1

echo "All run_client_integration_web_local tests passed."
