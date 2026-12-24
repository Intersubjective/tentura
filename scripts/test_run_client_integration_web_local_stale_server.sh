#!/usr/bin/env bash
# Behavioural tests for scripts/run_client_integration_web_local.sh when a
# tentura-server is already answering /health on :2080. The runner reuses a
# healthy server, so it must verify that the server's GraphQL schema is current
# (supports placement apply and the Field's post thumbnail and peer auto-tag
# selections) instead of trusting /health alone. An outdated server, or one whose
# schema cannot be verified, must never reach `flutter drive`.
#
# The script is copied into a scratch checkout. Everything the runner shells out
# to (curl, docker, flutter, google-chrome, chromedriver, ss, pgrep, pkill,
# fuser, lsof and the sibling helper scripts) is a stub, so the only reason to
# stop before `flutter drive` is the schema check. The curl stub serves the
# placement and post introspection fixtures for each schema state. It serves
# the peer field list only when the GraphQL POST selects it, under the alias
# actually requested (or under __type for an unaliased selection).
#
# Every probe and every flutter call is appended to one EVENTS log, which lets
# the tests assert the invariant "flutter drive only runs after the most recent
# schema probe saw a current schema".
set -euo pipefail

REAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${REAL_ROOT}/scripts/run_client_integration_web_local.sh"

[[ -f "$SCRIPT" ]] || { echo "missing $SCRIPT" >&2; exit 1; }

fail() {
  echo "FAIL: $1" >&2
  [[ -f "${OUT:-}" ]] && sed 's/^/  out: /' "$OUT" >&2
  [[ -f "${EVENTS:-}" ]] && sed 's/^/  event: /' "$EVENTS" >&2
  [[ -f "${CURL_LOG:-}" ]] && sed 's/^/  curl: /' "$CURL_LOG" >&2
  exit 1
}
ok() { echo "OK: $1"; }

TMP_BASE="$(mktemp -d)"
export TMPDIR="$TMP_BASE"
trap 'rm -rf "$TMP_BASE"' EXIT

stub() {
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"
  chmod +x "$1"
}

# run_case <name> <stale|missing_cover_thumb|missing_auto_tag_kinds|current|probe_fail|probe_empty|probe_errors|probe_html>
# Sets T, ROOT, OUT, EVENTS, CURL_LOG, RC. Runs the runner against a single
# integration target so no test discovery is needed.
run_case() {
  local name="$1" schema_state="$2"

  T="$TMP_BASE/$name"
  ROOT="$T/root"
  OUT="$T/out.log"
  EVENTS="$T/events.log"
  CURL_LOG="$T/curl.log"
  local BIN="$T/bin"
  mkdir -p "$ROOT/scripts" "$ROOT/packages/client" "$BIN"
  : >"$EVENTS"
  : >"$CURL_LOG"
  echo "$schema_state" >"$T/schema_state"
  cp "$SCRIPT" "$REAL_ROOT/scripts/"{hasura_apply_metadata,with_web_compiler_tmp}.sh "$ROOT/scripts/"
  mkdir -p "$ROOT/hasura"
  cp "$REAL_ROOT/hasura/metadata.json" "$ROOT/hasura/"
  cat >"$ROOT/.env" <<'EOF'
QA_AUTH_ENABLED=true
QA_SIMPLE_LOGIN_MODE=true
QA_AUTH_TOKEN=tok
EOF

  # A restarted server runs the current build: restarting heals an outdated
  # schema, but never an unverifiable one.
  stub "$ROOT/scripts/run-server-local.sh" '
echo started >>"$T_DIR/server_starts"
[[ "$(cat "$T_DIR/schema_state")" == stale ]] && echo current >"$T_DIR/schema_state"
exit 0'

  cat >"$BIN/curl" <<'EOF'
#!/usr/bin/env bash
# Keep each request on one line; the metadata upload contains a large JSON body.
request="$*"
printf '%s\n' "${request%%$'\n'*}" >>"$CURL_LOG"
url="" write_out="" output="" payload=""
while (($#)); do
  case "$1" in
    http*) url="$1"; shift ;;
    -w|--write-out) write_out="$2"; shift 2 ;;
    -o|--output) output="$2"; shift 2 ;;
    -d|--data|--data-raw|--data-binary|--json) payload="$2"; shift 2 ;;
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
    # Give a just-restarted server time to flip the schema state.
    sleep 0.3
    state="$(cat "$T_DIR/schema_state")"
    case "$state" in
      stale|current|missing_cover_thumb|missing_auto_tag_kinds)
        # Match the inline __type selection used by the runner. Introspection
        # asks for fields { name }, not for autoTagKinds as a literal in the
        # request. Return that name only when the served schema contains it.
        if ! body=$(jq -ce --arg state "$state" '
          .query as $query
          | {
              __type: {name: "ConstellationAnchorOpInput", kind: "INPUT_OBJECT"},
              __schema: {mutationType: {fields: [
                {name: "constellationAnchorUpsert"},
                {name: "constellationAnchorDelete"},
                {name: "constellationAnchorsApply"}
              ]}},
              post: {name: "ConstellationPost", fields: [{name: "coverThumb"}]}
            }
          | if $state == "stale" then
              .__type = null | .__schema.mutationType.fields |= map(select(.name != "constellationAnchorsApply"))
            elif $state == "missing_cover_thumb" then .post.fields = [{name: "id"}]
            else . end
          | reduce ($query | match(
              "(?<![A-Za-z0-9_])(?:(?<alias>[_A-Za-z][_0-9A-Za-z]*)\\s*:\\s*)?__type\\s*\\(\\s*name\\s*:\\s*\"ConstellationPeer\"\\s*\\)\\s*\\{(?<selection>(?:[^{}]|\\{[^{}]*\\})*)\\}";
              "g"
            ) | .captures | map({key: .name, value: .string}) | from_entries) as $peer (
              {data: ., requestedPeerFields: false};
              .data[$peer.alias // "__type"] = (
                {}
                | if ($peer.selection | test("\\bname\\b")) then .name = "ConstellationPeer" else . end
                | if ($peer.selection | test("\\bfields\\s*(?:\\([^()]*\\)\\s*)?\\{[^{}]*\\bname\\b[^{}]*\\}")) then
                    .fields = ([{name: "id"}] + if $state == "missing_auto_tag_kinds" then [] else [{name: "autoTagKinds"}] end)
                  else . end
              )
              | .requestedPeerFields = (.requestedPeerFields or (.data[$peer.alias // "__type"] | has("fields")))
            )
        ' <<<"$payload"); then
          echo "probe:$state" >>"$EVENTS"
          echo '{"errors":[{"message":"Invalid introspection request"}]}'
          exit 0
        fi
        if jq -e '.requestedPeerFields' <<<"$body" >/dev/null; then
          echo "probe:$state:peer-fields" >>"$EVENTS"
        else
          echo "probe:$state" >>"$EVENTS"
        fi
        jq -c '{data}' <<<"$body"
        ;;
      *)
        echo "probe:$state" >>"$EVENTS"
        case "$state" in
          probe_fail) exit 22 ;;
          probe_empty) ;;
          probe_errors) echo '{"errors":[{"message":"Not Found"}]}' ;;
          probe_html) echo '<html><body>502 Bad Gateway</body></html>' ;;
        esac
        ;;
    esac
    exit 0
    ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$BIN/curl"

  stub "$BIN/flutter" 'echo "flutter $*" >>"$EVENTS"
for arg in "$@"; do
  case "$arg" in
    --target=*) cat -- "${arg#--target=}" >>"$EVENTS" ;;
  esac
done'
  stub "$BIN/docker" 'exit 0'
  stub "$BIN/google-chrome" 'echo "Google Chrome 120.0.1.2"'
  stub "$ROOT/.local/chromedriver/chromedriver" 'echo "ChromeDriver 120.0.1.2"'
  stub "$BIN/ss" 'exit 0'
  # Never touch the host's processes or ports, whichever way a restart is done.
  stub "$BIN/pgrep" 'exit 1'
  stub "$BIN/pkill" 'exit 0'
  stub "$BIN/fuser" 'exit 1'
  stub "$BIN/lsof" 'exit 1'

  set +e
  env -u HASURA_URL -u METADATA_FILE TENTURA_WEB_E2E_WASM=0 PATH="$BIN:$PATH" CURL_LOG="$CURL_LOG" EVENTS="$EVENTS" T_DIR="$T" \
    timeout 45 bash "$ROOT/scripts/run_client_integration_web_local.sh" \
    integration_test/placement_probe_test.dart >"$OUT" 2>&1
  RC=$?
  set -e
}

probed_schema_endpoint() {
  grep -q '^probe:' "$EVENTS" && grep -q '/api/v2/graphql' "$CURL_LOG"
}

flutter_ran() { grep -q '^flutter' "$EVENTS"; }

# flutter drive may run only when the most recent schema probe saw a current
# schema (and there was one).
flutter_only_after_current_probe() {
  awk -v require_peer="${1:-}" '
    /^probe:/ { last = $0 }
    /^flutter/ {
      if (last != "probe:current:peer-fields" && (require_peer || last != "probe:current")) bad = 1
    }
    END { exit bad ? 1 : 0 }
  ' "$EVENTS"
}

# The runner printed an error that points at the server schema.
reported_schema_problem() {
  grep -iqE 'ERROR:.*(schema|graphql|introspect|stale|outdated|out.of.date|ConstellationAnchor)' "$OUT"
}

# assert_server_not_trusted: the run must stop before flutter with a schema
# error, without any acceptable restart having happened.
assert_rejected() {
  probed_schema_endpoint \
    || fail "runner must probe the reused server's /api/v2/graphql schema before trusting it"
  flutter_only_after_current_probe \
    || fail "flutter drive must not run unless the latest schema probe saw a current schema"
  ! flutter_ran || fail "flutter drive must not run against a server whose schema is not verified current"
  [[ "$RC" -ne 0 ]] || fail "runner must exit non-zero when the server schema is not verified current (rc=$RC)"
  reported_schema_problem || fail "runner must report an ERROR that names the server schema problem"
}

# Both runs use the same scratch checkout and target; only the served API
# schema changes. Check the compatible API even when the stale run fails its
# assertions, so a red baseline distinguishes rejection from a broken fixture.
assert_field_schema_compatibility() {
  local rejected=0
  run_case field_schema missing_cover_thumb
  (
    assert_rejected
    grep -qF 'ConstellationPost.coverThumb' "$OUT" || fail "runner must name the missing Field schema requirement"
    ! grep -q '/_qa/integration/bootstrap' "$CURL_LOG" || fail "runner must reject the stale API before QA bootstrap"
    ok "rejects a healthy server with placement apply but without the Field post thumbnail"
  ) || rejected=$?

  run_case field_schema current
  [[ "$RC" -eq 0 ]] || fail "the same command must succeed with the current API (rc=$RC)"
  grep -q '/_qa/integration/bootstrap' "$CURL_LOG" || fail "the current API must reach QA bootstrap"
  flutter_ran || fail "the same command must launch Flutter with the current API"
  flutter_only_after_current_probe || fail "Flutter must follow a current schema probe"
  ok "the same browser runner command succeeds once the API exposes the Field post thumbnail"
  return "$rejected"
}

# A server that predates ConstellationPeer.autoTagKinds cannot run the Field
# query (GraphQL validation fails), so the preflight must reject it.
assert_peer_auto_tag_kinds_compatibility() {
  local rejected=0
  run_case peer_auto_tag_kinds missing_auto_tag_kinds
  (
    assert_rejected
    grep -Fxq 'probe:missing_auto_tag_kinds:peer-fields' "$EVENTS" \
      || fail "the runner must ask the stale server for ConstellationPeer field names"
    grep -qE 'ERROR:.*ConstellationPeer\.autoTagKinds' "$OUT" \
      || fail "runner must identify ConstellationPeer.autoTagKinds in the rejection error"
    ! grep -q '/_qa/integration/bootstrap' "$CURL_LOG" || fail "runner must reject the stale API before QA bootstrap"
    ok "rejects a healthy server that lacks ConstellationPeer.autoTagKinds"
  ) || rejected=$?

  run_case peer_auto_tag_kinds current
  [[ "$RC" -eq 0 ]] || fail "the same command must succeed with the current API (rc=$RC)"
  grep -q '/_qa/integration/bootstrap' "$CURL_LOG" || fail "the current API must reach QA bootstrap"
  flutter_ran || fail "the same command must launch Flutter with the current API"
  flutter_only_after_current_probe require-peer-fields \
    || fail "Flutter must follow a current schema probe that asks for ConstellationPeer field names"
  ok "the same runner command succeeds once the API exposes ConstellationPeer.autoTagKinds"
  return "$rejected"
}

if [[ "${1:-}" == peer-auto-tag-kinds ]]; then
  assert_peer_auto_tag_kinds_compatibility
  exit 0
fi

if [[ "${1:-}" == field-schema-compatibility ]]; then
  assert_field_schema_compatibility
  exit 0
fi

# --- case 1: healthy server with an outdated schema --------------------------
# Either the runner refuses it, or it restarts the server and verifies the new
# schema is current before running the tests.
run_case outdated_schema stale
probed_schema_endpoint \
  || fail "runner must probe the reused server's /api/v2/graphql schema before trusting it"
flutter_only_after_current_probe \
  || fail "flutter drive must not run unless the latest schema probe saw a current schema"
if flutter_ran; then
  [[ -f "$T/server_starts" ]] \
    || fail "an outdated server may only be used after it was restarted with a current build"
  [[ "$RC" -eq 0 ]] || fail "after restarting an outdated server the run must succeed (rc=$RC)"
  ok "restarts an outdated server and verifies the schema before the test run"
else
  [[ "$RC" -ne 0 ]] || fail "runner stopped before flutter but exited 0 for an outdated server"
  reported_schema_problem || fail "runner must report an ERROR that names the outdated server schema"
  ok "rejects a healthy server whose schema lacks the placement apply mutation"
fi

# --- case 2: Field schema compatibility -------------------------------------
assert_field_schema_compatibility

# --- case 3: schema probe cannot be verified ---------------------------------
for state in probe_fail probe_empty probe_errors probe_html; do
  run_case "unverifiable_$state" "$state"
  assert_rejected
  ok "does not accept a server whose schema probe fails ($state)"
done

# --- case 4: healthy server with a current schema ----------------------------
run_case current_schema current
probed_schema_endpoint \
  || fail "runner must probe the reused server's /api/v2/graphql schema before trusting it"
grep -q 'tentura-server OK' "$OUT" || fail "a current server must be reused (rc=$RC)"
grep -q 'QA bootstrap OK' "$OUT" || fail "runner must pass the QA bootstrap check with a current server"
[[ ! -f "$T/server_starts" ]] || fail "a current healthy server must not be restarted"
flutter_ran || fail "runner must reach the test run against a current server (rc=$RC)"
[[ "$(grep -c '^flutter' "$EVENTS")" -eq 1 ]] || fail "flutter drive must run once for the one requested target"
grep -Fxq "export 'integration_test/placement_probe_test.dart' show main;" "$EVENTS" \
  || fail "flutter drive must target the requested integration test"
flutter_only_after_current_probe || fail "flutter drive must follow a current schema probe"
[[ "$RC" -eq 0 ]] || fail "run against a current server must succeed (rc=$RC)"
ok "reuses a healthy server that meets the schema requirements and runs the tests"

# --- case 5: Field peer auto-tag schema compatibility ------------------------
assert_peer_auto_tag_kinds_compatibility

echo "All run_client_integration_web_local stale-server tests passed."
