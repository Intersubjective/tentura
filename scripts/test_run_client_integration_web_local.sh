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

echo "All run_client_integration_web_local tests passed."
