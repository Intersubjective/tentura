#!/usr/bin/env bash
# Feed an overlay diagnostic to the same lint gate CI uses.
set -euo pipefail

real_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

package=packages/client
rule=no_raw_overlay_in_features
location=lib/features/example/ui/overlays.dart:3:7
ok="check-custom-lints: $package OK"
mkdir -p "$root/scripts" "$root/$package/lib/ui/l10n" "$root/$package/lib/app/router"
cp "$real_root/scripts/check-custom-lints.sh" "$root/scripts/"
# This scratch package supplies analyzer output and needs no code generation.
touch "$root/$package/lib/ui/l10n/l10n.dart" "$root/$package/lib/app/router/root_router.gr.dart"
gate="$root/scripts/check-custom-lints.sh"
baseline_file="$root/scripts/custom-lint-baseline.txt"
fixture="$root/analyzer_output.txt"
stdout="$root/stdout"
stderr="$root/stderr"
printf '   info - %s - Use showTenturaAdaptiveSheet with TenturaSheetHeader and TenturaSheetActions. - %s\n' \
  "$location" "$rule" >"$fixture"

failures=0
check() {
  local description="$1"
  shift
  if ! "$@"; then
    echo "FAIL: $description" >&2
    failures=$((failures + 1))
  fi
}

run_gate() {
  status=0
  TENTURA_ANALYZER_OUTPUT="$fixture" TENTURA_ANALYZER_STATUS=0 \
    bash "$gate" "$package" >"$stdout" 2>"$stderr" || status=$?
}

bash "$gate" --print-rules | tr '|' '\n' >"$root/rules"
check "the gate lists $rule" grep -Fxq "$rule" "$root/rules"

# An omitted rule has a baseline of zero.
: >"$baseline_file"
run_gate
check 'one raw overlay exceeds the zero baseline' test "$status" -eq 1
check 'the gate explains why it rejected the overlay' \
  grep -Fq "$rule is over its baseline (1 > 0)" "$stderr"
check 'the gate prints the diagnostic location on stderr' \
  grep -Fq "$location" "$stderr"

printf '%s %s 1\n' "$package" "$rule" >"$baseline_file"
run_gate
check 'the gate accepts one overlay at a baseline of one' test "$status" -eq 0
check 'the gate reports the diagnostic count and its baseline' \
  grep -Fxq "$rule: 1 (baseline: 1)" "$stdout"
check 'the gate prints OK when the diagnostic matches the baseline' \
  grep -Fxq "$ok" "$stdout"

if ((failures)); then
  cat "$stdout" "$stderr" >&2
  exit 1
fi
echo "OK: the lint gate enforces the baseline for $rule"
