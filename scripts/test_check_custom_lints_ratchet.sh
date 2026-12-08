#!/usr/bin/env bash
# Run the real lint gate with a deterministic dart analyze command on PATH.
set -euo pipefail

scripts_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

client=packages/client
server=packages/server
mkdir -p "$root/bin" "$root/scripts" "$root/$client/lib/ui/l10n" "$root/$client/lib/app/router" \
  "$root/$server/lib/domain/entity" "$root/$server/lib/data/database"
touch "$root/$client/lib/ui/l10n/l10n.dart" "$root/$client/lib/app/router/root_router.gr.dart" \
  "$root/$server/lib/domain/entity/jwt_entity.freezed.dart" \
  "$root/$server/lib/data/database/tentura_db.g.dart"
cp "$scripts_dir/check-custom-lints.sh" "$root/scripts/"

cat >"$root/bin/dart" <<'DART'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" != analyze ]]; then
  printf 'Unexpected Dart command in analyzer fixture: %s\n' "$*" >&2
  exit 2
fi
printf '%s\n' "$PWD" >"$ANALYZER_CWD"
cat "$ANALYZER_FIXTURE"
DART
chmod +x "$root/bin/dart"

baseline="$root/scripts/custom-lint-baseline.txt"
diagnostics="$root/analyzer.log"
gate_output="$root/gate.log"
ratchet_output="$root/ratchet.log"
edges=no_raw_edge_insets
radii=no_raw_border_radius
graphql=no_raw_graphql_in_dart
ok="check-custom-lints: $client OK"
failures=0

diagnostic() {
  printf '   info - %s - Use a design-system token or generated document. - %s\n' "$1" "$2"
}

run_gate() {
  status=0
  : >"$root/analyzer.cwd"
  env -u TENTURA_ANALYZER_OUTPUT -u TENTURA_ANALYZER_STATUS \
    PATH="$root/bin:$PATH" ANALYZER_FIXTURE="$diagnostics" ANALYZER_CWD="$root/analyzer.cwd" \
    bash "$root/scripts/check-custom-lints.sh" "$1" >"$gate_output" 2>&1 || status=$?
  # The gate already echoes the analyzer log. Require locations in its own
  # ratchet report, so the raw diagnostic echo cannot satisfy the assertions.
  grep -Fvx -f "$diagnostics" "$gate_output" >"$ratchet_output" || [[ $? == 1 ]]
  if ! grep -Fxq "$root/$1" "$root/analyzer.cwd"; then
    fail "the gate must run dart analyze at the $1 package root"
  fi
}

fail() {
  printf 'FAIL: %s (gate exit %s)\n' "$*" "$status" >&2
  cat "$ratchet_output" >&2
  failures=$((failures + 1))
}

expect_client_rejection() {
  if ((status == 0)) || grep -Fxq "$ok" "$gate_output"; then
    fail "$1 must fail without printing OK"
  fi
}

expect_report_locations() {
  local rule="$1" location
  local missing=()
  shift
  grep -Fq "$rule" "$ratchet_output" || fail "ratchet report must name $rule"
  for location in "$@"; do
    grep -Eq "${location//./[.]}([^0-9]|$)" "$ratchet_output" \
      || missing+=("$location")
  done
  if ((${#missing[@]})); then
    fail "ratchet report for $rule must list ${missing[*]}"
  fi
}

printf '%s %s 2\n' "$client" "$edges" >"$baseline"
{
  diagnostic lib/a.dart:1:1 "$edges"
  diagnostic lib/a.dart:2:1 "$edges"
  diagnostic lib/b.dart:7:1 "$edges"
} >"$diagnostics"
run_gate "$client"
expect_client_rejection 'a rule with three violations and a baseline of two'
expect_report_locations "$edges" lib/a.dart:1 lib/a.dart:2 lib/b.dart:7

{
  diagnostic lib/a.dart:1:1 "$edges"
  diagnostic lib/a.dart:2:1 "$edges"
  diagnostic lib/c.dart:4:1 "$graphql"
} >"$diagnostics"
run_gate "$client"
expect_client_rejection 'a rule with one violation and no baseline line'
expect_report_locations "$graphql" lib/c.dart:4

printf '%s %s 15\n%s %s 6\n' "$client" "$edges" "$client" "$radii" >"$baseline"
radius_locations=()
{
  for ((line = 1; line <= 14; line++)); do
    diagnostic "lib/a.dart:$line:1" "$edges"
  done
  for ((line = 1; line <= 7; line++)); do
    radius_locations+=("lib/b.dart:$line")
    diagnostic "lib/b.dart:$line:1" "$radii"
  done
} >"$diagnostics"
run_gate "$client"
expect_client_rejection 'an over-baseline rule offset by a drop in another rule'
expect_report_locations "$radii" "${radius_locations[@]}"
if ! grep -Fi "$radii" "$ratchet_output" | \
  grep -Ei 'above|over|exceed|\b7\b.*\b6\b' >/dev/null; then
  fail "the ratchet must explain that $radii exceeded its baseline of six"
fi

printf '%s %s 3\n' "$client" "$edges" >"$baseline"
{
  diagnostic lib/a.dart:1:1 "$edges"
  diagnostic lib/a.dart:2:1 "$edges"
} >"$diagnostics"
run_gate "$client"
expect_client_rejection 'a rule that dropped from three violations to two'
if ! grep -Fi "$edges" "$ratchet_output" | grep -Ei 'lower' | grep -E '\b2\b' >/dev/null; then
  fail "the gate must say to lower the baseline for $edges to 2"
fi

printf '%s %s 2\n%s %s 1\n' "$client" "$edges" "$client" "$radii" >"$baseline"
{
  diagnostic lib/a.dart:1:1 "$edges"
  diagnostic lib/a.dart:1:1 "$edges"
  diagnostic lib/a.dart:1:2 "$edges"
  diagnostic lib/a.dart:1:1 "$radii"
} >"$diagnostics"
run_gate "$client"
if ((status != 0)) || ! grep -Fxq "$ok" "$gate_output"; then
  fail 'a client with every deduplicated rule count at its baseline must pass and print OK'
fi

printf 'Analyzing server...\nNo issues found!\n' >"$diagnostics"
run_gate "$server"
if ((status != 0)); then
  fail 'a clean server with no baseline lines must pass'
fi

if ((failures)); then
  exit 1
fi
echo 'OK: custom lint counts are ratcheted independently by rule'
