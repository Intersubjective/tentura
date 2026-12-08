#!/usr/bin/env bash
#
# Runs `dart analyze` for a package and enforces the tentura_lints custom rules.
#
# Why this exists instead of a plain `flutter analyze` / `dart analyze` step:
#
#   1. `flutter analyze` does not load analyzer plugins at all, so it never
#      reports a single tentura_lints diagnostic. Only `dart analyze` does.
#   2. Plugin diagnostics appear only when the analysis target is the package
#      root (`dart analyze` with no argument) or a single file. Passing a
#      subdirectory (`dart analyze lib`) silently drops them.
#   3. Most custom rules report at `info` severity, which `dart analyze` never
#      treats as fatal, so they cannot gate CI on their own. Plugin diagnostics
#      also honour neither `analyzer: errors:` severity overrides nor
#      `// ignore:` comments, so severity cannot be raised in config either.
#
# Run the analyzer correctly, then ratchet each custom rule against its
# checked-in count. Both increases and decreases fail the gate.
#
# Usage: scripts/check-custom-lints.sh <package-dir>
#        scripts/check-custom-lints.sh --print-rules   (the rule alternation)
#        (baselines live in scripts/custom-lint-baseline.txt)

set -euo pipefail

CUSTOM_RULES='no_domain_to_data_or_ui_import|no_cubit_to_data_service_import|no_map_dynamic_in_use_case_api|no_raw_graphql_in_dart|no_inline_font_size|cubit_requires_use_case_for_multi_repos|no_operational_raw_color|no_operational_raw_text_style|no_operational_pill_widgets_in_beacon_view|no_raw_edge_insets|no_parallel_design_system_widget|no_raw_border_radius|no_raw_circular_progress_in_features|no_raw_image_or_avatar_in_features|no_raw_overlay_in_features|no_request_domain_entity|no_router_import_outside_app|use_tentura_top_bar'

if [[ "${1:-}" == "--print-rules" ]]; then
  echo "$CUSTOM_RULES"
  exit 0
fi

PKG="${1:?usage: check-custom-lints.sh <package-dir>}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASELINE_FILE="$REPO_ROOT/scripts/custom-lint-baseline.txt"

out="$(mktemp)"
trap 'rm -f "$out"' EXIT

cd "$REPO_ROOT/$PKG"

# Generated client sources are gitignored; CI runs codegen before this script.
# Local/agent runs often invoke only this script — bootstrap when outputs are absent.
if [[ "$PKG" == "packages/client" ]]; then
  need_codegen=
  [[ -f lib/ui/l10n/l10n.dart ]] || need_codegen=1
  [[ -f lib/app/router/root_router.gr.dart ]] || need_codegen=1
  if [[ -n "$need_codegen" ]]; then
    echo "check-custom-lints: bootstrapping packages/client codegen..."
    flutter gen-l10n
    dart run build_runner build -d
  fi
elif [[ "$PKG" == "packages/server" ]]; then
  if [[ ! -f lib/domain/entity/jwt_entity.freezed.dart \
     || ! -f lib/data/database/tentura_db.g.dart ]]; then
    echo "check-custom-lints: bootstrapping packages/server codegen..."
    dart run build_runner build -d
  fi
fi

# CI runs the analyzer once per package through scripts/check-analysis.sh,
# which hands its output here and to check-analyze-baseline.sh.
if [[ -n "${TENTURA_ANALYZER_OUTPUT:-}" ]]; then
  cp "$TENTURA_ANALYZER_OUTPUT" "$out"
  analyze_status="${TENTURA_ANALYZER_STATUS:?TENTURA_ANALYZER_STATUS must accompany TENTURA_ANALYZER_OUTPUT}"
else
  # No target argument on purpose: see note (2) above.
  set +e
  dart analyze --no-fatal-warnings >"$out" 2>&1
  analyze_status=$?
  set -e
fi

cat "$out"

if [[ $analyze_status -ne 0 ]]; then
  echo "check-custom-lints: dart analyze failed for $PKG (errors present)" >&2
  exit "$analyze_status"
fi

# Plugin failures can be reported even when `dart analyze` exits successfully.
if grep -Eq 'An error occurred while (executing an analyzer plugin|setting up the analyzer plugin)' "$out"; then
  echo "check-custom-lints: analyzer plugin failed for $PKG; custom rules may not have run" >&2
  exit 1
fi

awk -v package="$PKG" -v rules="$CUSTOM_RULES" '
  BEGIN {
    rule_count = split(rules, ordered, /[|]/)
    for (i = 1; i <= rule_count; i++) known[ordered[i]] = 1
  }
  FILENAME == ARGV[1] {
    if (NF == 0 || $1 ~ /^#/) next
    if (NF != 3 || !($2 in known) || $3 !~ /^[0-9]+$/ || (($1, $2) in listed)) {
      printf "%s:%d: expected one <package> <custom rule> <count> row per rule\n", FILENAME, FNR > "/dev/stderr"
      invalid = 1
      next
    }
    listed[$1, $2] = 1
    if ($1 == package) baseline[$2] = $3
    next
  }
  /^[[:space:]]*(info|warning|error) - / {
    fields = split($0, diagnostic, " - ")
    rule = diagnostic[fields]
    location = diagnostic[2]
    # One diagnostic can be reported by multiple analysis roots.
    if (fields >= 4 && (rule in known) && !seen[rule, location]++) {
      locations[rule, ++count[rule]] = location
    }
  }
  END {
    if (invalid) exit 2
    printf "\n── tentura_lints: %s ──\n", package
    for (i = 1; i <= rule_count; i++) {
      rule = ordered[i]
      actual = count[rule] + 0
      allowed = baseline[rule] + 0
      if (actual || allowed) printf "%s: %d (baseline: %d)\n", rule, actual, allowed
      if (actual > allowed) {
        printf "%s is over its baseline (%d > %d). Current locations:\n", rule, actual, allowed > "/dev/stderr"
        for (j = 1; j <= actual; j++) printf "  %s\n", locations[rule, j] > "/dev/stderr"
        failed = 1
      } else if (actual < allowed) {
        printf "Lower the baseline for %s to %d in %s.\n", rule, actual, ARGV[1] > "/dev/stderr"
        failed = 1
      }
    }
    exit (failed ? 1 : 0)
  }
' "$BASELINE_FILE" "$out"

echo "check-custom-lints: $PKG OK"
