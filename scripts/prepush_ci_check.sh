#!/usr/bin/env bash
# Run the pre-push checks that the landing gates do not cover. Usage: $0 [base-ref]
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
if (( $# > 1 )); then
  echo 'Usage: scripts/prepush_ci_check.sh [base-ref]' >&2
  exit 2
fi
base=${1-origin/main}

results=()
failed=0
record() {
  local name=$1 status=$2
  case $status in
    skipped) results+=("$name | skipped") ;;
    0) results+=("$name | PASS") ;;
    *)
      results+=("$name | FAIL ($status)")
      printf '%s failed (exit %s)\n' "$name" "$status" >&2
      failed=1
      ;;
  esac
}
check() {
  local name=$1 rc=0
  shift
  "$@" || rc=$?
  record "$name" "$rc"
}

run_client_shard() {
  local files=$2 entries report="$3/client--client-$1.json"
  local -a paths
  mapfile -t paths <<< "$files"
  entries=$(python3 ../../scripts/gen_test_bundles.py . --chunks 2 --balance client "${paths[@]}") || return "$?"
  if [[ -z $entries ]]; then
    echo 'Bundle generation returned no entry points' >&2
    return 1
  fi
  mapfile -t paths <<< "$entries"
  rm -f -- "$report" || return "$?"
  ../../scripts/run_with_test_cleanup.sh -- flutter test --dart-define=ENV=test \
    --dart-define-from-file=env/test.env --exclude-tags pg \
    --file-reporter "json:$report" "${paths[@]}"
}

client_checks() {
  local count changed affected='' files index shard label rc state
  count=$(sed -nE 's/^[[:space:]]+CLIENT_SHARDS:[[:space:]]+([1-9][0-9]*)[[:space:]]*$/\1/p' .github/workflows/pipeline.yml)
  if [[ ! $count =~ ^[1-9][0-9]*$ ]]; then
    echo 'Expected one positive CLIENT_SHARDS value in the CI workflow' >&2
    record client-shards 2
    return
  fi
  rc=0
  changed=$(git diff --name-only "$base..HEAD" -- packages/client) || rc=$?
  if (( rc == 0 )) && [[ -n $changed ]]; then
    affected=$(python3 scripts/affected_tests.py packages/client --range-base "$base") || rc=$?
  fi
  if (( rc != 0 )) || [[ -z $affected ]]; then
    for (( index=1; index<=count; index++ )); do
      label="client-shard-$index/$count"
      if (( rc != 0 )); then record "$label" "$rc"; else record "$label" skipped; fi
    done
    return
  fi

  # Bundle filenames are shared in this checkout. Lock generation through
  # execution so two pre-push runs cannot replace each other's entry points.
  state=.dart_tool/prepush-ci
  rc=0
  cd packages/client && mkdir -p "$state/reports" && exec 9>"$state/lock" && flock 9 || rc=$?
  for (( index=1; index<=count; index++ )); do
    shard="$index/$count"
    label="client-shard-$shard"
    if (( rc != 0 )); then
      record "$label" "$rc"
    elif files=$(python3 ../../scripts/ci_select_tests.py test --shard "$shard" --balance client); then
      if grep -Fxf <(printf '%s\n' "$affected") <<< "$files" >/dev/null; then
        check "$label" run_client_shard "$index" "$files" "$state/reports"
      else
        record "$label" skipped
      fi
    else
      record "$label" "$?"
    fi
  done
  exec 9>&-
  cd "$root" || exit 1
}

root=$PWD
check client-version bash scripts/bump_client_version.sh --check "$base"
check legal-pages python3 -m unittest scripts.test_render_legal
client_checks
# The architecture suite can launch multiple analyzers on the same checkout.
# Give those tests one worker so their analyzer caches have only one writer.
check server-architecture scripts/run_tests.sh -j 1 server-files test/architecture
# Wall-clock-sensitive tests (tag `timing`) never run in bead gates; they run
# here and in CI, serially and alone (docs/testing-resource-profile.md).
check timing-sweep scripts/run_tests.sh timing-sweep
# Last: the slowest check, on real browsers against the local stack.
check browser-smoke scripts/prepush_browser_smoke.sh
printf '\nSummary\n'
printf '%s\n' "${results[@]}"
exit "$failed"
