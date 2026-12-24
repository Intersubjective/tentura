#!/usr/bin/env bash
# Real QA signup against local Docker services, Tentura API, and Caddy.
# Run from the repository root through scripts/run_with_test_cleanup.sh.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

if [[ ! -d scripts/e2e_focus/node_modules/playwright ]]; then
  npm ci --prefix scripts/e2e_focus --ignore-scripts --no-audit --no-fund \
    --cache "${XDG_CACHE_HOME:-$HOME/.cache}/npm"
fi

export INVITE_SIGNUP_ARTIFACTS="${INVITE_SIGNUP_ARTIFACTS:-$(mktemp -d /tmp/tentura-invite-signup.XXXXXX)}"
mkdir -p "$INVITE_SIGNUP_ARTIFACTS"
printf 'Invite signup artifacts in %s\n' "$INVITE_SIGNUP_ARTIFACTS"

owned_pids=()
stop_owned_processes() {
  local pid
  for pid in "${owned_pids[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  for pid in "${owned_pids[@]}"; do
    wait "$pid" 2>/dev/null || true
  done
}
trap stop_owned_processes EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

reachable() {
  curl --silent --fail --insecure --max-time 1 --output /dev/null "$1"
}

wait_until_ready() {
  local url="$1" pid="$2" log="$3" attempt
  for attempt in {1..60}; do
    if reachable "$url"; then return 0; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 1
  done
  printf 'Local stack unavailable at %s. See %s\n' "$url" "$log" >&2
  return 1
}

api_health=http://127.0.0.1:2080/health
if ! reachable "$api_health"; then
  api_log="$INVITE_SIGNUP_ARTIFACTS/api.log"
  DEBUG_MODE=false ./scripts/run-server-local.sh >"$api_log" 2>&1 &
  owned_pids+=("$!")
  wait_until_ready "$api_health" "$!" "$api_log"
fi

landing=https://dev.lvh.me:9443/invite/
if ! reachable "$landing"; then
  caddy_log="$INVITE_SIGNUP_ARTIFACTS/caddy.log"
  XDG_DATA_HOME="$INVITE_SIGNUP_ARTIFACTS/caddy-data" \
    XDG_CONFIG_HOME="$INVITE_SIGNUP_ARTIFACTS/caddy-config" \
    LOCAL_USE_FLUTTER_PROXY=off \
    caddy run --config Caddyfile.local >"$caddy_log" 2>&1 &
  owned_pids+=("$!")
  wait_until_ready "$landing" "$!" "$caddy_log"
fi

timeout "${INVITE_SIGNUP_TIMEOUT:-110s}" node --test "${@:-scripts/e2e_invite_signup/request_invite_phone.test.mjs}"
