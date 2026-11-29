#!/usr/bin/env bash
# Run each selected Chrome journey independently so a cold browser startup
# cannot hold the verifier open. Preserve failures reported by the tests.
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
if [[ $# -eq 0 ]]; then
  printf 'Usage: %s integration_test/<test>.dart ...\n' "$0" >&2
  exit 127
fi

log_dir="$(mktemp -d)"
trap 'rm -rf -- "$log_dir"' EXIT
test_status=0

for target in "$@"; do
  for attempt in 1 2; do
    log="$(mktemp "$log_dir/journey.XXXXXXXX")"
    printf '[browser regression] Running %s (attempt %s/2).\n' "$target" "$attempt"
    if timeout --kill-after=15s 4m \
      "$repo/scripts/run_client_integration_web_local.sh" "$target" \
      >"$log" 2>&1; then
      cat "$log"
      break
    else
      status=$?
    fi
    cat "$log"
    if [[ "$status" == 1 ]] &&
       grep -Fq 'Failure in method:' "$log" &&
       grep -Fxq "[integration] FAIL: $target" "$log"; then
      test_status=1
      break
    fi
    if [[ "$attempt" == 1 && ( "$status" == 124 || "$status" == 137 ) ]]; then
      printf '[browser regression] %s hit the runner deadline. Retrying once.\n' "$target" >&2
      continue
    fi
    printf '[browser regression] %s exited %s without a completed test result.\n' \
      "$target" "$status" >&2
    exit 127
  done
done

exit "$test_status"
