#!/usr/bin/env bash
# Field browser journeys that reuse the sheet-frames fixture require a real
# 375x667 content viewport (constellation_sheet_frames_web_test.dart
# _initializeBrowserTests). The runner must give every such target the same
# window as the sheet-frames suite, not the 1600x1024 default.
#
# Scope: this checks the runner's target -> --browser-dimension mapping only.
# That the two Field journeys then pass their in-app setup assertion is
# proven only by a real browser run of scripts/run_client_integration_web_local.sh
# on those targets (pre-push), not by this stubbed test.
# Every case runs even when an earlier one fails; the script exits non-zero
# at the end if any case failed.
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

# A real, unmapped desktop journey (the runner never reads the file).
OTHER_TARGET=integration_test/people_list_row_web_test.dart
SHARED_FIXTURE_TARGET=integration_test/constellation_sheet_frames_web_test.dart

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
  # The joined-cards phone journey seeds a fixture before driving.
  stub "$ROOT/packages/client/integration_test/support/seed_joined_phone_fixture.sh" 'echo owner'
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

# expect_dimension <label> <target> <dimension[|alternative...]>
# Accepts any listed equivalent form (e.g. "375x667|375x667@1").
expect_dimension() {
  local label="$1" target="$2" accepted="$3"
  [[ "$RC" -eq 0 ]] || fail "$label: run must succeed (rc=$RC)"
  [[ "$(grep -c '^flutter' "$EVENTS")" -eq 1 ]] || fail "$label: flutter drive must run once"
  grep -Fq "$(basename "$target")" "$EVENTS" \
    || fail "$label: flutter drive entrypoint must import $target"
  ! flutter_line | grep -Eq -- ' --(profile|release)( |$)' \
    || fail "$label: the default runner must use debug mode"
  local entrypoint
  entrypoint=$(sed -n 's/^entrypoint|//p' "$EVENTS")
  [[ "$entrypoint" =~ ^tentura_web_e2e_[a-z0-9_]+\.dart$ ]] \
    || fail "$label: the debug entrypoint visible during flutter drive must satisfy Dart file_names (got $entrypoint)"
  [[ ! -e "$ROOT/packages/client/$entrypoint" ]] \
    || fail "$label: the generated entrypoint must be removed after the run"
  local actual
  actual=$(flutter_line | sed -n 's/.*--browser-dimension=\([^ ]*\).*/\1/p')
  [[ "|$accepted|" == *"|$actual|"* ]] \
    || fail "$label: flutter drive --browser-dimension must be one of [$accepted], got '$actual'"
}

FAILS=()
# check <label> <target> <dimension[|alt]> [BROWSER_DIMENSION]
check() {
  local label="$1" target="$2" accepted="$3" override="${4:-}"
  run_case "$(basename "$target" .dart)" "$target" "$override"
  if (expect_dimension "$label" "$target" "$accepted") 2>"$TMP_BASE/err.log"; then
    ok "$label"
  else
    cat "$TMP_BASE/err.log" >&2
    FAILS+=("$label")
  fi
}

# 375x667 content viewport; the "@1" suffix is an equivalent spelling.
SHEET_VIEWPORT='375x667|375x667@1'
check "sheet frames keep the pinned phone viewport" "$SHARED_FIXTURE_TARGET" "$SHEET_VIEWPORT"
for t in constellation_preview_actions_web_test constellation_person_panel_shared_work_web_test; do
  check "$t gets the 375x667 viewport its setup asserts" "integration_test/$t.dart" "$SHEET_VIEWPORT"
done

# Existing mappings must survive the change.
check "request threads keep 390x844" integration_test/request_threads_navigation_test.dart 390x844
for t in constellation_add_person_gestures_test constellation_tag_hull_drag_test \
  constellation_placeholder_invite_banner_phone_test constellation_placeholder_joined_cards_phone_test \
  constellation_placeholder_map_accessibility_phone_test constellation_placeholder_tag_focus_phone_test \
  constellation_trust_chain_edges_phone_test request_lifecycle_create_forward_inbox_test \
  forward_picker_capability_chips_web_test fact_history_phone_web_test fact_pick_from_available_test \
  fact_quote_photo_album_test post_bud_invite_phone_web_test post_chat_message_link_test; do
  check "$t keeps 375x810" "integration_test/$t.dart" 375x810
done

# Unlisted targets must keep the desktop default.
check "unlisted targets keep 1600x1024" "$OTHER_TARGET" 1600x1024
check "explicit BROWSER_DIMENSION still wins" integration_test/constellation_preview_actions_web_test.dart 1280x800 1280x800

if ((${#FAILS[@]})); then
  echo "FAILED ${#FAILS[@]} case(s):" >&2
  printf '  - %s\n' "${FAILS[@]}" >&2
  exit 1
fi
echo "All field phone viewport tests passed."
