#!/usr/bin/env bash
# Exercise the real lint gate with analyzer output supplied as in CI.
set -euo pipefail

real_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture="$real_root/scripts/fixtures/design_system_widget_reuse/analyzer_output.txt"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

package=packages/client
rule=no_parallel_design_system_widget
location=lib/features/example/ui/widget/example.dart:3:7
ok="check-custom-lints: $package OK"
mkdir -p "$root/scripts" "$root/$package/lib/ui/l10n" "$root/$package/lib/app/router"
cp "$real_root/scripts/check-custom-lints.sh" "$root/scripts/"
# Generated files keep the scratch package on the output-only analysis path.
touch "$root/$package/lib/ui/l10n/l10n.dart" "$root/$package/lib/app/router/root_router.gr.dart"
gate="$root/scripts/check-custom-lints.sh"
baseline_file="$root/scripts/custom-lint-baseline.txt"
stdout="$root/stdout"
stderr="$root/stderr"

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

# A missing row means a baseline of zero. It lets this case exercise
# diagnostic counting independently of the gate's baseline-file validation.
: >"$baseline_file"
run_gate
check 'one reuse diagnostic exceeds the zero baseline' test "$status" -ne 0
check 'the gate explains why it rejected the diagnostic' \
  grep -Fq "$rule is over its baseline (1 > 0)" "$stderr"
check 'the gate prints the diagnostic location on stderr' \
  grep -Fq "$location" "$stderr"
if grep -Fxq "$ok" "$stdout"; then
  echo 'FAIL: the gate prints OK when the diagnostic exceeds the baseline' >&2
  failures=$((failures + 1))
fi

printf '%s %s 1\n' "$package" "$rule" >"$baseline_file"
run_gate
check 'the gate accepts one diagnostic at a baseline of one' test "$status" -eq 0
check 'the gate reports the diagnostic count and its baseline' \
  grep -Fxq "$rule: 1 (baseline: 1)" "$stdout"
check 'the gate prints OK when the diagnostic matches the baseline' \
  grep -Fxq "$ok" "$stdout"

if ((failures)); then
  cat "$stdout" "$stderr" >&2
  exit 1
fi
echo "OK: the lint gate enforces the baseline for $rule"
