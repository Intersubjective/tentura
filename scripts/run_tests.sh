#!/usr/bin/env bash
#
# Balanced local/agent test runs: one profile per kind of suite, a memory-aware
# `-j`, tag runs that load only the files carrying the tag, and every run
# through run_with_test_cleanup.sh (which also queues runs machine-wide, so two
# suites never overlap). Use this instead of hand-written `dart test` lines.
#
# Profiles (run from the repo root):
#   server-files <test files...>  server suites you name (pg allowed)
#   server-affected               server tests the files changed vs HEAD reach
#                                 (scripts/affected_tests.py; a rerun on the
#                                 same HEAD runs only what changed since the
#                                 last green one, AFFECTED_FULL=1 for all)
#   server-unit                   dart test --exclude-tags pg, without toolchain
#   server-pg                     pg suites, without mr / perf / load
#   server-mr                     mr suites (always -j 1), without perf / load
#   server-gates                  analyzer baseline + custom lints (direct, as CI)
#   server-regression             server-gates + server-unit + server-pg, and
#                                 server-mr when the change touches Field /
#                                 visibility / trust code
#   client-files <test paths...>  flutter test on the paths you name
#   client-affected               client tests the files changed vs HEAD reach
#                                 (as server-affected)
#   client-all                    the whole client suite
#   client-gates                  analyzer baseline + custom lints
#
# Green cache: server-gates, client-gates, server-unit and client-all are not
# run again when the same profile passed on this exact tree (same HEAD, same
# snapshot of the working tree, untracked files included) in the last
# RUN_TESTS_GREEN_TTL_MIN minutes (default 240, an Alloy run's wall-time
# budget). Any edit gives another snapshot and runs it. RUN_TESTS_FRESH=1
# always runs. (The *-affected profiles have their own stamp, below.)
#
# Options (before the profile): --dry-run prints the commands; -j N overrides
# the computed concurrency. Never run perf or load suites here: they are
# manual measurements on an idle machine.
#
# Concurrency: -j = clamp(MemAvailable / per-suite budget, 1, profile cap),
# read once at start. Budgets and caps come from the measurements in
# docs/testing-resource-profile.md: on an idle 16-core / 61 GB machine every
# profile stays under ~7 GB, so the caps (CPU, Postgres, timing-sensitive
# tests) bind long before memory does; the budgets only bite when something
# else already holds the RAM.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRAP="$ROOT/scripts/run_with_test_cleanup.sh"
SELECT="$ROOT/scripts/ci_select_tests.py"

# profile -> "budget_mib cap"
declare -A BUDGET=(
  [server-unit]="1000 8"
  [server-files]="1500 4"
  [server-pg]="1500 6"
  [server-mr]="0 1"
  [client]="1500 8"
)

dry_run=0
force_j=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) dry_run=1; shift ;;
    -j) force_j="$2"; shift 2 ;;
    -h|--help) sed -n '2,36p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) break ;;
  esac
done
[[ $# -ge 1 ]] || { sed -n '2,36p' "$0" | sed 's/^# \?//'; exit 2; }
profile="$1"; shift

log() { printf '[run-tests] %s\n' "$*" >&2; }

mem_available_mib() {
  awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo
}

concurrency() {
  local key="$1" budget cap avail j
  if [[ -n "$force_j" ]]; then echo "$force_j"; return; fi
  read -r budget cap <<<"${BUDGET[$key]}"
  if [[ "$budget" -eq 0 ]]; then echo "$cap"; return; fi
  avail="$(mem_available_mib)"
  j=$(( avail / budget ))
  (( j > cap )) && j=$cap
  (( j < 1 )) && j=1
  echo "$j"
}

run() {
  local timeout="$1"; shift
  log "$* (timeout $timeout)"
  if [[ "$dry_run" -eq 1 ]]; then return 0; fi
  "$WRAP" --timeout "$timeout" -- "$@"
}

# `dart test` keeps every compiled kernel (~20-25 MB per test file) in TMPDIR
# until it exits, and TMPDIR is RAM (see run_with_test_cleanup.sh): a full
# server run in one call held 15-20 GB. Big file lists therefore run in
# chunks of TENTURA_TEST_CHUNK files (default 80, ~2 GB); every chunk runs
# even after a failure, and the profile fails if any chunk did.
# Usage: run_chunked <timeout> <dart test args...> -- <files...>
run_chunked() {
  local timeout="$1"; shift
  local -a args=() files=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do args+=("$1"); shift; done
  [[ "${1:-}" == "--" ]] && shift
  files=("$@")
  local size="${TENTURA_TEST_CHUNK:-80}" total="${#files[@]}" i=0 n=0 rc=0 failed=()
  local chunks=$(( (total + size - 1) / size ))
  while (( i < total )); do
    n=$((n + 1))
    log "chunk $n/$chunks (${#files[@]} files total)"
    if ! run "$timeout" "${args[@]}" "${files[@]:i:size}"; then
      rc=1
      failed+=("$n")
    fi
    i=$((i + size))
  done
  (( rc == 0 )) || log "failed chunks: ${failed[*]} of $chunks"
  return "$rc"
}

# Test files under packages/server/test that carry none of the given tags.
server_files_without_tags() {
  local -A skip=()
  local tag f
  for tag in "$@"; do
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      skip["$f"]=1
    done < <(server_test_files --tag "$tag")
  done
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    [[ -n "${skip[$f]:-}" ]] || echo "$f"
  done < <(server_test_files)
}

# 0 when the library-level @Tags (before `library;`) of a server test file
# (relative to packages/server) carry the given quoted tag. awk's own exit
# status, no pipe, so pipefail cannot misreport it.
server_header_has_tag() {
  awk -v tag="$1" '/^library/ {exit} /^@Tags/ {t=1} t && index($0, "\x27" tag "\x27") || t && index($0, "\"" tag "\"") {found=1; exit} END {exit !found}' "$ROOT/packages/server/$2"
}

# Match literal tags in annotations and group/test arguments, including multiline lists.
server_declares_tag() {
  grep -zEq "(@Tags\\(|\\btags[[:space:]]*:)[[:space:]]*(const[[:space:]]+)?(\\[[^]]*)?['\"]$1['\"]" \
    "$ROOT/packages/server/$2"
}

server_test_files() {
  (cd "$ROOT/packages/server" && python3 "$SELECT" test "$@")
}

# Changed or untracked files under a package, relative to the package.
changed_in() {
  local pkg="$1"
  (cd "$ROOT" && { git diff --name-only HEAD -- "$pkg"; git ls-files --others --exclude-standard -- "$pkg"; } |
    sed -n "s|^$pkg/||p" | sort -u)
}

# Sets array $1 to the test files (relative to package $2) that the files
# changed vs HEAD can reach: transitive import-graph selection with fallbacks
# for inputs the graph cannot see (scripts/affected_tests.py; why a change
# selected the whole package goes to stderr). A selector failure aborts the
# profile instead of running nothing.
#
# A green run stores "<HEAD> <snapshot tree>" per package in the worktree's
# git dir or in the user cache when Git metadata is read-only. The next run
# on the same HEAD selects only what changed since that snapshot.
# AFFECTED_FULL=1 ignores the stamp. Call affected_green after the tests pass.
affected_tests() {
  local -n selected="$1"
  local pkg="$2" list head s_head s_tree cache_key
  local -a since=()
  head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
  affected_snapshot="$(python3 "$ROOT/scripts/affected_tests.py" --snapshot)"
  # No HEAD or no snapshot (not a git checkout): no stamp, full selection.
  if [[ -z "$head" || -z "$affected_snapshot" ]]; then
    affected_snapshot=""
  else
    affected_snapshot="$head $affected_snapshot"
    affected_stamp="$(git -C "$ROOT" rev-parse --path-format=absolute --git-path "tentura-affected-green-${pkg//\//-}")"
    if [[ ! -w "${affected_stamp%/*}" ]]; then
      cache_key="$(sha256sum <<< "${affected_stamp%/*}")"
      affected_stamp="${XDG_CACHE_HOME:-$HOME/.cache}/tentura/affected-stamps/${cache_key%% *}/${affected_stamp##*/}"
    fi
  fi
  if [[ -n "$affected_snapshot" && -z "${AFFECTED_FULL:-}" && -f "$affected_stamp" ]] &&
    read -r s_head s_tree < "$affected_stamp" && [[ "$s_head" == "$head" ]]; then
    if [[ "$affected_snapshot" == "$s_head $s_tree" ]]; then
      log "$pkg: nothing changed since the last green affected run (AFFECTED_FULL=1 reruns)"
      selected=()
      return 0
    fi
    since=(--since "$s_tree")
    log "$pkg: selecting only what changed since the last green affected run on this HEAD (AFFECTED_FULL=1 for all)"
  fi
  list="$(python3 "$ROOT/scripts/affected_tests.py" "$pkg" "${since[@]}")"
  mapfile -t selected < <(printf '%s' "$list" | sed '/^$/d')
}

affected_green() (
  (( dry_run )) && return 0
  [[ -n "$affected_snapshot" ]] || return 0
  local staged_stamp
  mkdir -p -- "${affected_stamp%/*}"
  staged_stamp="$(mktemp -- "$affected_stamp.XXXXXX")"
  trap 'rm -f -- "$staged_stamp"' EXIT
  printf '%s\n' "$affected_snapshot" > "$staged_stamp"
  mv -fT -- "$staged_stamp" "$affected_stamp"
)

# Green cache for whole profiles (see the header). The stamp holds
# "<HEAD> <snapshot tree> <epoch>" per profile in the worktree's git dir; it
# is written only when the profile passed and left the snapshot as it found
# it (a profile that rewrote tracked or untracked files proves nothing about
# the new tree).
GREEN_PROFILES=" server-gates client-gates server-unit client-all "
green_key=""
green_stamp=""

green_hit() {
  [[ "$GREEN_PROFILES" == *" $profile "* ]] || return 1
  (( dry_run )) && return 1
  [[ -z "${RUN_TESTS_FRESH:-}" ]] || return 1
  local head snap s_head s_tree s_time age ttl
  head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || return 1
  snap="$(python3 "$ROOT/scripts/affected_tests.py" --snapshot 2>/dev/null)" || return 1
  [[ -n "$head" && -n "$snap" ]] || return 1
  green_key="$head $snap"
  green_stamp="$(git -C "$ROOT" rev-parse --git-path "tentura-green-$profile" 2>/dev/null)" || return 1
  [[ "$green_stamp" == /* ]] || green_stamp="$ROOT/$green_stamp"
  [[ -f "$green_stamp" ]] && read -r s_head s_tree s_time < "$green_stamp" || return 1
  [[ "$s_head $s_tree" == "$green_key" && "$s_time" =~ ^[0-9]+$ ]] || return 1
  age=$(( $(date +%s) - s_time ))
  ttl=$(( ${RUN_TESTS_GREEN_TTL_MIN:-240} * 60 ))
  (( age >= 0 && age <= ttl )) || return 1
  log "$profile: passed on this exact tree $(( age / 60 )) min ago; not run again (RUN_TESTS_FRESH=1 reruns)"
}

green_store() {
  [[ -n "$green_key" && -n "$green_stamp" ]] || return 0
  local snap head
  head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || return 0
  snap="$(python3 "$ROOT/scripts/affected_tests.py" --snapshot 2>/dev/null)" || return 0
  if [[ "$head $snap" != "$green_key" ]]; then
    log "$profile changed the tree while it ran; not caching its result"
    return 0
  fi
  { printf '%s %s\n' "$green_key" "$(date +%s)" > "$green_stamp"; } 2>/dev/null || true
}

touches_mr_area() {
  changed_in packages/server | grep -qE '(constellation|visib|meritrank|trust|graph|/migration/m[0-9]+\.dart)'
}

server_manual_suite() {
  local f="$1"
  if server_header_has_tag perf "$f" || server_header_has_tag load "$f"; then
    log "skipping perf/load suite (manual measurement): $f"
    return 0
  fi
  return 1
}

server_file_chunks() {
  local j="$1"; shift
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 30m dart test -j "$j" -x perf -x load "${test_options[@]}" -- "$@")
}

server_files() {
  local -a files=()
  local f
  # perf and load suites are manual measurements on an idle machine (see the
  # header): an affected-tests selection must not pull them into a gate.
  for f in "$@"; do
    server_manual_suite "$f" || files+=("$f")
  done
  (( ${#files[@]} > 0 )) || { log "no server test files"; return 0; }
  # mr-tagged files must not share the run with others: split them out.
  # rss-isolated files (RSS-growth bound) run one by one, after the shared run.
  # A wide affected selection can include both suites. Use each suite's
  # measured concurrency instead of sharing the lower targeted-file cap.
  local -a mr=() rest=() isolated=() unit=() multi_connection=()
  local rc=0
  for f in "${files[@]}"; do
    if grep -qE "['\"]mr['\"]" "$ROOT/packages/server/$f" 2>/dev/null; then mr+=("$f")
    elif server_header_has_tag rss-isolated "$f"; then isolated+=("$f")
    elif [[ "$profile" == server-affected ]]; then
      if server_declares_tag multi-connection "$f"; then multi_connection+=("$f")
      elif server_declares_tag pg "$f" || server_header_has_tag toolchain "$f"; then rest+=("$f")
      else unit+=("$f"); fi
    else rest+=("$f"); fi
  done
  if (( ${#unit[@]} > 0 )); then
    server_file_chunks "$(concurrency server-unit)" "${unit[@]}" || rc=1
  fi
  if (( ${#rest[@]} > 0 )); then
    local budget=server-files
    if [[ "$profile" == server-affected ]]; then budget=server-pg; fi
    server_file_chunks "$(concurrency "$budget")" "${rest[@]}" || rc=1
  fi
  if (( ${#multi_connection[@]} > 0 )); then
    server_file_chunks 1 "${multi_connection[@]}" || rc=1
  fi
  if (( ${#mr[@]} > 0 )); then
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      run 30m dart test "${test_options[@]}" -j 1 -x perf -x load "${mr[@]}") || rc=1
  fi
  for f in "${isolated[@]}"; do
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      run 10m dart test "${test_options[@]}" -j 1 -x perf -x load "$f") || rc=1
  done
  return "$rc"
}

# Open question (2026-12-06): the Alloy landing gate runs server-unit next
# to server-affected for every packages/server diff. Dropping it would need
# proof that the affected selection holds every unit test the diff can break;
# scripts/affected_tests.py is a documented heuristic (runtime file readers
# are matched by path strings, a rerun on the same HEAD selects only what
# changed since the last green stamp), so that cannot be shown from the
# definitions and server-unit stays. Evidence for the owner: 2026-11-22..12-06,
# server-unit took ~30 h in 224 gate runs; in all 15 red gate runs its
# failing files were also in an affected / server-files selection of the
# same Alloy run.
server_unit() {
  local j; j="$(concurrency server-unit)"
  # toolchain suites re-run the analyzer gates; server-gates runs those directly.
  local -a files; mapfile -t files < <(server_files_without_tags pg toolchain)
  (cd "$ROOT/packages/server" && \
    run_chunked 25m dart test -j "$j" --exclude-tags pg -x toolchain -- "${files[@]}")
}

gates() {
  local pkg="$1"
  (cd "$ROOT" && run 2m python3 scripts/check_cross_package_imports.py)
  (cd "$ROOT" && run 10m bash scripts/check-analysis.sh "$pkg")
  # #808: warns (never fails) when a Flutter upgrade should re-test
  # multi-threaded skwasm.
  if [[ "$pkg" == packages/client ]]; then
    (cd "$ROOT" && bash scripts/check_skwasm_single_thread.sh)
    # #746: warns (never fails) when a Flutter upgrade should re-check the
    # flutter#195316 patch in Dockerfile.builder.
    (cd "$ROOT" && bash scripts/check_flutter_semantics_patch.sh)
  fi
}

server_pg() {
  local j; j="$(concurrency server-pg)"
  # A file whose library-level @Tags has mr is excluded whole by -x mr
  # (server_mr runs it); passing it anyway makes a chunk made only of such
  # files fail with "No tests ran".
  local -a files=() isolated=() all f; mapfile -t all < <(server_test_files --tag pg)
  for f in "${all[@]}"; do
    if server_manual_suite "$f"; then continue; fi
    if ! server_header_has_tag mr "$f"; then
      if server_header_has_tag rss-isolated "$f"; then
        isolated+=("$f")
      else
        files+=("$f")
      fi
    fi
  done
  # RSS includes every isolate in a dart test process. Keep these suites out
  # of shared chunks, while still running them even if a shared chunk fails.
  local rc=0
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 40m dart test -j "$j" --tags pg -x mr -x perf -x load -- "${files[@]}") || rc=1
  for f in "${isolated[@]}"; do
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      run 10m dart test -j 1 --tags pg -x mr -x perf -x load "$f") || rc=1
  done
  return "$rc"
}

server_mr() {
  local -a files=() all f; mapfile -t all < <(server_test_files --tag mr)
  for f in "${all[@]}"; do
    server_manual_suite "$f" || files+=("$f")
  done
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 45m dart test -j 1 --tags mr -x perf -x load -- "${files[@]}")
}

client_vm_run() (
  local j="$1"; shift
  local -a entrypoints=("$@")
  cd "$ROOT/packages/client" || return
  # Large affected runs otherwise spend most of the landing budget compiling
  # and starting one runner per file. Use the same bundles and isolation rules
  # as CI without changing the selected files.
  if [[ "$profile" == client-affected ]] && (( $# >= 80 )); then
    log "bundling $# client VM test files"
    if (( ! dry_run )); then
      local run_dir bundle_dir paths
      mkdir -p test/.dart_tool || return
      run_dir="$(mktemp -d test/.dart_tool/affected.XXXXXX)" || return
      bundle_dir="$run_dir/_bundle"
      trap 'rm -f -- "$bundle_dir"/bundle_*_test.dart; rmdir -- "$bundle_dir" "$run_dir"' EXIT
      mkdir "$bundle_dir" || return
      paths="$(python3 "$ROOT/scripts/gen_test_bundles.py" . --chunks "$((j * 2))" \
        --balance client --output-dir "$bundle_dir" "$@")" || return
      mapfile -t entrypoints <<<"$paths"
    fi
  fi
  run 60m flutter test -j "$j" \
    --dart-define=ENV=test --dart-define-from-file=env/test.env "${entrypoints[@]}"
)

client_run() {
  local j; j="$(concurrency client)"
  # This browser-only regression needs trusted CDP input, provided by its
  # runner. Keep it in the selection, but execute it outside the VM batch.
  local native_test="test/features/constellation/constellation_overlapping_dot_browser_touch_test.dart"
  local native_runner="test/support/browser/run_overlapping_dot_touch.mjs"
  local native=0 rc=0 f
  local -a vm=()
  for f in "$@"; do
    if [[ "$f" == "$native_test" ]]; then
      native=1
    else
      vm+=("$f")
      if [[ -d "$ROOT/packages/client/$f" && "$native_test" == "${f%/}/"* ]]; then
        native=1
      fi
    fi
  done
  # No paths is the complete client profile, including the native regression.
  (( $# > 0 )) || native=1
  if (( $# == 0 || ${#vm[@]} > 0 )); then
    client_vm_run "$j" "${vm[@]}" || rc=1
  fi
  if (( native )); then
    (cd "$ROOT/packages/client" && run 8m node "$native_runner") || rc=1
  fi
  return "$rc"
}

test_paths=() test_options=()
parse_file_args() {
  local package_dir="$ROOT/packages/${profile%-files}" path resolved
  while (( $# )); do
    path="$1"; shift
    case "$path" in
      --plain-name|--name|--tags|-t|--exclude-tags|-x|--platform|-p|\
      --concurrency|-j|--timeout|--reporter|-r|--file-reporter|\
      --test-randomize-ordering-seed|--total-shards|--shard-index|-n)
        test_options+=("$path")
        if (( $# )); then test_options+=("$1"); shift; fi
        continue ;;
      --) continue ;;
      -*) test_options+=("$path"); continue ;;
    esac
    resolved="$path"
    [[ "$path" == /* ]] || resolved="$package_dir/$path"
    if [[ ! -e "$resolved" ]]; then
      printf 'malformed command: test path not found: %s\n' "$path" >&2
      exit 2
    fi
    test_paths+=("$path")
  done
}

if [[ "$profile" == client-files || "$profile" == server-files ]]; then
  parse_file_args "$@"
fi

if green_hit; then exit 0; fi

case "$profile" in
  server-files) server_files "${test_paths[@]}" ;;
  server-affected) affected_tests t packages/server; server_files "${t[@]}"; affected_green ;;
  server-unit) server_unit ;;
  server-pg) server_pg ;;
  server-mr) server_mr ;;
  server-gates) gates packages/server ;;
  client-gates) gates packages/client ;;
  server-regression)
    gates packages/server
    server_unit
    server_pg
    if touches_mr_area; then server_mr; else log "server-mr skipped: no Field/visibility/trust change"; fi
    ;;
  client-files) client_run "$@" ;;
  client-affected)
    affected_tests t packages/client
    if (( ${#t[@]} == 0 )); then log "no affected client tests"; else client_run "${t[@]}"; fi
    affected_green
    ;;
  client-all) client_run ;;
  *) log "unknown profile: $profile"; exit 2 ;;
esac
# Reached only when the profile passed (set -e ends the script on a failure).
green_store
