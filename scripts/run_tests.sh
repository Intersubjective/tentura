#!/usr/bin/env bash
#
# Balanced local/agent test runs: one profile per kind of suite, a memory-aware
# `-j`, tag runs that load only the files carrying the tag, and every run
# through run_with_test_cleanup.sh. Multiple profiles run in order unless
# explicitly allowed to overlap. Put a profile that takes test paths last.
#
# Profiles (run from the repo root):
#   server-files <test paths...>  server suites you name (pg allowed)
#   server-affected               server tests the files changed vs HEAD reach
#                                 (scripts/affected_tests.py; a rerun on the
#                                 same HEAD runs only what changed since the
#                                 last green one, AFFECTED_FULL=1 for all)
#   server-affected-db            server-affected without the server-fast files;
#                                 the landing gate runs server-fast first and
#                                 this after it (own green stamp)
#                                 Both affected profiles run their server files
#                                 longest measured first (gate_test_durations.py)
#   server-unit                   dart test --exclude-tags pg, without toolchain
#   server-fast                   non-pg architecture and release configuration checks (143 s wall time)
#                                 Dropped for speed (nested builds and timed reads):
#                                 test/compatible_client_release_checks_test.dart
#   server-pg                     pg suites, without mr / perf / load
#   server-mr                     mr suites (always -j 1), without perf / load
#   server-gates                  analyzer baseline + custom lints (direct, as CI)
#   server-regression             server-gates + server-unit + server-pg, and
#                                 server-mr when the change touches Field /
#                                 visibility / trust code
#   client-files <test paths...>  flutter test on the paths you name
#   client-fast                   architecture and localization checks (70 s wall time)
#   client-affected               client tests the files changed vs HEAD reach
#                                 (as server-affected)
#   client-all                    the whole client suite
#   client-gates                  analyzer baseline + custom lints
#   timing-sweep [paths...]       only the `timing`-tagged tests (wall-clock
#                                 bounds, real sleeps, latency budgets), server
#                                 then client VM then client browser (Chrome),
#                                 serially (-j 1, exclusive lane); optional
#                                 repo-relative paths narrow it. Pre-push and the
#                                 nightly CI audit run it.
#
# Timing-sensitive tests: every other profile excludes `timing` inside its one
# merged exclusion selector (-x "... || timing", callers' -x folded in) and
# drops files whose library-level @Tags carry it (scripts/test_tags.py), so a
# bead gate never runs them; asking a -files profile for `--tags timing` is an
# error. See docs/testing-resource-profile.md "Timing-sensitive tests".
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
# The -files profiles expand directories recursively to sorted *_test.dart paths.
# server-files also expands package-relative test globs. Repeat --plain-name
# to run each named test independently.
#
# ALLOY_GATE_BASE sets the base commit SHA or ref for both affected profiles.
# They select changes in base..HEAD plus working-tree changes (including
# untracked files), without using the local green-run stamp. Unset or empty
# uses the usual comparison against HEAD and its stamp. An invalid ref fails.
#
# Concurrency: -j = clamp(memory headroom / per-suite budget, 1, profile cap),
# using host MemAvailable bounded by cgroup v2 headroom at batch start.
# Budgets and caps come from the measurements in
# docs/testing-resource-profile.md (2026-12-13 cap measurement on an idle
# 16-core / 61 GB machine, 3 runs per cap): a cap is raised only when the wall
# time improves by at least 10 % with an identical failure set and the peak
# stays under 12 GB. server-files went 4 -> 8 (-11 %, 6.6 GB peak); server-unit
# (8), client (8) and server-pg (6) stay, because a higher cap bought under
# 10 % and, for client and server-pg, pushed the peak above 12 GB.
# The server-affected multi-connection group went 1 -> 3 on 2026-12-15
# (-59 % median, 5.1 GB peak, same failure set in every run).
# TENTURA_TEST_MAX_JOBS=N lowers every computed -j to at most N, for hosts
# smaller than the measured one. It never raises -j, and -j N overrides it.

set -euo pipefail

# Selection markers are created here and written from package directories.
if [[ -n "${TMPDIR:-}" && "$TMPDIR" != /* ]]; then
  export TMPDIR="$PWD/$TMPDIR"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRAP="$ROOT/scripts/run_with_test_cleanup.sh"
SELECT="$ROOT/scripts/ci_select_tests.py"

# profile -> "budget_mib cap"
declare -A BUDGET=(
  [server-unit]="1000 8"
  [server-files]="1500 8"
  [server-pg]="1500 6"
  [server-mr]="0 1"
  [multi-connection]="1500 3"
  [client]="1500 8"
)

# Exact profile groups allowed to overlap. The optional third profile is
# an operator opt-in after the server-unit interference checks. Its work
# stays in the client lane, after the client profile.
declare -A OVERLAP_ALLOW_MATRIX=(
  [server-mr+client-all]=1
  [server-mr+client-affected]=1
  [server-mr+client-all+server-unit]=1
  [server-mr+client-affected+server-unit]=1
)

dry_run=0
force_j=""
max_jobs="${TENTURA_TEST_MAX_JOBS:-0}"
[[ "$max_jobs" =~ ^[0-9]+$ ]] || { echo "TENTURA_TEST_MAX_JOBS must be a whole number: $max_jobs" >&2; exit 2; }
max_jobs=$(( 10#$max_jobs ))
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) dry_run=1; shift ;;
    -j) force_j="$2"; shift 2 ;;
    -h|--help) sed -n '2,53p' "$0" | sed 's/^# \?//'; exit 0 ;;
    *) break ;;
  esac
done
[[ $# -ge 1 ]] || { sed -n '2,66p' "$0" | sed 's/^# \?//'; exit 2; }
log() { printf '[run-tests] %s\n' "$*" >&2; }

mem_available_mib() {
  awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo
}

cgroup_headroom_mib() {
  local available="$1" id controllers group dir current ceiling remaining file
  if [[ -r /proc/self/cgroup ]]; then
    while IFS=: read -r id controllers group; do
      [[ "$id" == 0 && -z "$controllers" && "$group" == /* ]] || continue
      dir="/sys/fs/cgroup${group%/}"
      # An unlimited service can still share a capped slice with its peers.
      # Count file cache too: reclaiming it can stall both lanes if it is in use.
      while [[ "$dir" == /sys/fs/cgroup/* || "$dir" == /sys/fs/cgroup ]]; do
        if [[ -r "$dir/memory.current" ]] && read -r current < "$dir/memory.current" &&
           [[ "$current" =~ ^[0-9]+$ ]]; then
          for file in memory.high memory.max; do
            if [[ -r "$dir/$file" ]] && read -r ceiling < "$dir/$file" &&
               [[ "$ceiling" =~ ^[0-9]+$ ]]; then
              remaining=$(( (ceiling > current ? ceiling - current : 0) / 1048576 ))
              (( remaining >= available )) || available="$remaining"
            fi
          done
        fi
        dir="${dir%/*}"
      done
      break
    done < /proc/self/cgroup
  fi
  echo "$available"
}

concurrency() {
  local key="$1" budget cap avail headroom j
  read -r budget cap <<<"${BUDGET[$key]}"
  avail="$(mem_available_mib)"
  if (( budget == 0 )); then
    j="$cap"
  elif [[ -n "$force_j" ]]; then
    j="$force_j"
  else
    headroom="$(cgroup_headroom_mib "$avail")"
    if (( headroom < avail )); then
      log "$profile ${test_lane:-exclusive} cgroup memory headroom=$headroom MiB"
    fi
    j=$(( headroom / budget ))
    (( j > cap )) && j=$cap
    (( max_jobs > 0 && j > max_jobs )) && j=$max_jobs
    (( j < 1 )) && j=1
  fi
  log "$profile ${test_lane:-exclusive} MemAvailable=$avail MiB -j $j"
  echo "$j"
}

# Batches run serially within a profile, but in different subshells. The
# last reporter counters are cumulative: count passes and failures, not skips.
record_batch_count() {
  awk -v RS='[\r\n]' '
    { gsub(/\033\[[0-9;]*m/, "") }
    match($0, /^[0-9]+:[0-9]+ \+[0-9]+( ~[0-9]+)?( -[0-9]+)?:/) {
      $0 = substr($0, 1, RLENGTH)
      count = $2 + 0
      if ($NF ~ /^-/) count -= $NF
    }
    END { print count + 0 }
  ' "$profile_dir/output" >> "$profile_dir/counts"
}

# Tests a green stamp vouches for when this run executed none itself.
cached_executed=""

profile_executed() {
  awk '{sum += $1} END {print sum + 0}' "$profile_dir/counts"
}

finish_profile() {
  if [[ -n "$cached_executed" ]]; then
    printf 'ALLOY_EVIDENCE component=%s executed=%s cached=stamp\n' "$profile" "$cached_executed" >&2
  else
    printf 'ALLOY_EVIDENCE component=%s executed=%s\n' "$profile" "$(profile_executed)" >&2
  fi
  rm -rf -- "$profile_dir"
}

# Defer only failures attributable to files in this invocation; never feed
# arbitrary output back to the runner as arguments.
record_failed_files() {
  python3 - "$gate_dir/output" "$@" >> "$gate_dir/failed" <<'PYTHON'
import os, re, sys

selected = {os.path.abspath(p): p for p in sys.argv[2:] if p.endswith('_test.dart')}
failure = re.compile(r'^\d+:\d+ \+\d+(?: ~\d+)? -\d+: (?:loading )?(.+?_test\.dart)(?::.*)? \[E\]$')
failed = set()
with open(sys.argv[1], errors='replace') as output:
    for line in output:
        match = failure.match(re.sub(r'\x1b\[[0-9;]*m', '', line).strip())
        if match:
            path = os.path.abspath(match[1])
            if path not in selected:
                sys.exit(1)
            failed.add(selected[path])
if not failed:
    sys.exit(1)
for path in sorted(failed):
    print(path)
PYTHON
}

# Shell-style quoting for the logged command (selectors contain spaces).
quote_args() {
  local a out=()
  for a in "$@"; do
    if [[ -z "$a" || "$a" =~ [[:space:]\|\&\(\)\'\"] ]]; then out+=("'${a//\'/\'\\\'\'}'"); else out+=("$a"); fi
  done
  printf '%s' "${out[*]}"
}

run() {
  local timeout="$1" rc=0; shift
  log "$(quote_args "$@") (timeout $timeout)"
  if [[ "$dry_run" -eq 1 ]]; then return 0; fi
  local -a command=("$WRAP" --timeout "$timeout" -- "$@") status
  if [[ "$2" == test ]]; then
    TENTURA_TEST_TIMING_SWEEP="${timing_sweep:-0}" TENTURA_TEST_LANE="${test_lane:-}" "${command[@]}" 2>&1 | tee "$profile_dir/output" || {
      status=("${PIPESTATUS[@]}")
      (( status[1] == 0 )) || return 1
      rc="${status[0]}"
    }
    if (( ! retrying )); then record_batch_count || return 1; fi
  else
    TENTURA_TEST_TIMING_SWEEP="${timing_sweep:-0}" TENTURA_TEST_LANE="${test_lane:-}" "${command[@]}" || rc=$?
  fi
  # 79: the runner found no test to run. A batch the profile selected by
  # itself can lose every test to the tag filters (a file whose only `mr`
  # test is `perf`, say): skip it. A selection the caller made (files, names, tags)
  # may span batches: one empty batch is fine as long as another ran a test
  # (selection_ran, checked per selection by run_profile). Every sweep batch
  # must run something.
  if [[ "${2:-}" == test ]]; then
    if (( rc == 79 && ${allow_empty:-0} )); then
      log "no tests left in this batch after the tag filters; skipped"
      rc=0
    elif (( rc == 79 )) && [[ -n "${selection_ran:-}" ]]; then
      log "no test in this batch matched the selection; another batch must run one"
      rc=0
    elif (( rc != 79 )) && [[ -n "${selection_ran:-}" ]]; then
      : > "$selection_ran/ran"
    fi
  fi
  if [[ -n "${LANE_ACCEPTANCE_EVENTS:-}" ]]; then
    "$LANE_ACCEPTANCE_PYTHON" "$LANE_ACCEPTANCE_SCRIPT" --observe "$profile" "$rc" "$@" || return 1
  fi
  if [[ -n "${gate_dir:-}" && "$2" == test ]] && (( rc > 0 && rc < 124 )); then
    record_failed_files "$@" || return "$rc"
    return 0
  fi
  return "$rc"
}

# Retry once after all chunks, through the same scheduler so lane isolation,
# tags and timeouts still apply. An unclassified failure aborts either pass.
run_gate() (
  if (( dry_run )); then "$@"; return; fi
  local gate_dir="$profile_dir" file
  local -a retry
  "$@" || return "$?"
  [[ -s "$gate_dir/failed" ]] || return 0
  mapfile -t retry < "$gate_dir/failed"
  : > "$gate_dir/failed" || return 1
  log "retrying ${#retry[@]} failed test files"
  retrying=1
  TENTURA_TEST_CHUNK="${#retry[@]}" "$1" "${retry[@]}" || return "$?"
  for file in "${retry[@]}"; do
    grep -Fxq -- "$file" "$gate_dir/failed" || log "flaky (passed on retry): $file"
  done
  [[ ! -s "$gate_dir/failed" ]]
)

# Merge a nonzero status without letting an ordinary failure mask an
# incomplete run (timeout or kill).
merge_test_failure() {
  local -n merged_status="$1"
  if (( $2 >= 124 )); then
    merged_status=124
  elif (( merged_status == 0 )); then
    merged_status=1
  fi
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
  local size="${TENTURA_TEST_CHUNK:-80}" total="${#files[@]}" i=0 n=0 rc=0 chunk_rc failed=()
  local chunks=$(( (total + size - 1) / size ))
  while (( i < total )); do
    n=$((n + 1))
    log "chunk $n/$chunks (${#files[@]} files total)"
    chunk_rc=0
    run "$timeout" "${args[@]}" "${files[@]:i:size}" || chunk_rc=$?
    if (( chunk_rc != 0 )); then
      failed+=("$n")
      merge_test_failure rc "$chunk_rc"
      # Timed out or killed: some tests never ran, so the failures it printed
      # are not the whole story. Exit 124 says so (never 1, which reads as
      # "these tests failed").
      if (( chunk_rc >= 124 )); then
        log "INCOMPLETE: chunk $n stopped with exit $chunk_rc before all its tests ran"
      fi
    fi
    i=$((i + size))
  done
  (( rc == 0 )) || log "failed chunks: ${failed[*]} of $chunks"
  return "$rc"
}

# Sets array $1 to the non-empty output lines of the command after it and
# returns the command's status. A `< <(command)` process substitution would
# hide a failing producer and leave an empty (or partial) list instead, so the
# command runs in a capture first; only printf feeds the pipe to mapfile (a
# here-string of a long list, ~80 KB for the server, needs a writable TMPDIR).
lines_into() {
  # Locals carry a lines_ prefix: the nameref must not resolve to one of
  # them when a caller names its array `all`, `text` or `line`.
  local -n lines_out="$1"; shift
  local lines_text lines_line
  local -a lines_read=()
  lines_text="$("$@")" || return "$?"
  mapfile -t lines_read < <(printf '%s\n' "$lines_text")
  lines_out=()
  for lines_line in "${lines_read[@]}"; do
    [[ -z "$lines_line" ]] || lines_out+=("$lines_line")
  done
}

# Reorders array $1 (server test paths) longest measured first
# (scripts/gate_test_durations.py, table scripts/gate_test_durations.json), so
# run_chunked fills its chunks with the long suites first instead of leaving
# them to start late and run on alone. Only the order changes: the result
# must hold exactly the same paths, or the given order is kept.
order_longest_first() {
  local -n order_files="$1"
  (( ${#order_files[@]} > 1 )) || return 0
  local -a order_read=()
  # Each sort runs in its own status-checked assignment: inside [[ ]] a failing
  # sort would be ignored and two empty results would compare equal.
  local sorted_read sorted_given
  if lines_into order_read python3 "$ROOT/scripts/gate_test_durations.py" order -- "${order_files[@]}" &&
    sorted_read="$(printf '%s\n' "${order_read[@]}" | LC_ALL=C sort)" &&
    sorted_given="$(printf '%s\n' "${order_files[@]}" | LC_ALL=C sort)" &&
    [[ -n "$sorted_read" && "$sorted_read" == "$sorted_given" ]]; then
    order_files=("${order_read[@]}")
  else
    log "kept the selection order: scripts/gate_test_durations.py gave no usable order"
  fi
}

# Test files under packages/server/test that carry none of the given tags.
# Fails when any file discovery fails.
server_files_without_tags() {
  local -A skip=()
  local tag f
  local -a listed=()
  for tag in "$@"; do
    lines_into listed server_test_files --tag "$tag" || return 1
    for f in "${listed[@]}"; do skip["$f"]=1; done
  done
  lines_into listed server_test_files || return 1
  for f in "${listed[@]}"; do
    [[ -n "${skip[$f]:-}" ]] || echo "$f"
  done
}

# 0 when the library-level @Tags (before `library;`) of a server test file
# (relative to packages/server) carry the given quoted tag. awk's own exit
# status, no pipe, so pipefail cannot misreport it.
server_header_has_tag() {
  header_has_tag "$1" "$ROOT/packages/server/$2"
}

# The same for any test file path.
header_has_tag() {
  awk -v tag="$1" '/^library/ {exit} /^@Tags/ {t=1} t && index($0, "\x27" tag "\x27") || t && index($0, "\"" tag "\"") {found=1; exit} END {exit !found}' "$2"
}

# Timing-sensitive tests (tag `timing`: wall-clock bounds, real sleeps,
# latency budgets) run only in timing-sweep. scripts/test_tags.py is the one
# declaration-aware parser for them (comments, typed lists, several
# annotations, `part` files).
TAGS="$ROOT/scripts/test_tags.py"

# Sets array $1 to `-x <selector>`: one boolean selector that ORs the given
# tags, `timing` (outside timing-sweep) and the caller's own exclusions.
# Flutter keeps only the last --exclude-tags, so there is exactly one.
exclusion_args() {
  local -n exclusion_out="$1"; shift
  local -a parts=("$@") alternatives=() pieces=()
  local part piece selector=""
  exclusion_out=()
  parts+=("${caller_exclusions[@]}")
  (( ${timing_sweep:-0} )) || parts+=(timing)
  for part in "${parts[@]}"; do
    IFS=, read -r -a pieces <<< "$part"
    for piece in "${pieces[@]}"; do
      piece="${piece#"${piece%%[![:space:]]*}"}" piece="${piece%"${piece##*[![:space:]]}"}"
      [[ -n "$piece" ]] || continue
      [[ "$piece" =~ ^[[:alnum:]_-]+$ ]] || piece="($piece)"
      [[ " ${alternatives[*]} " == *" $piece "* ]] || alternatives+=("$piece")
    done
  done
  (( ${#alternatives[@]} )) || return 0
  for piece in "${alternatives[@]}"; do selector+="${selector:+ || }$piece"; done
  exclusion_out=(-x "$selector")
}

# Prints the given files of package $3 that scripts/test_tags.py $1 finds
# carrying tag $2 (`browser` takes no tag: pass "").
tagged_files() {
  local mode="$1" tag="$2" pkg="$3"; shift 3
  if [[ "$mode" == browser ]]; then
    printf '%s\n' "$@" | python3 "$TAGS" browser "$ROOT/$pkg"
  else
    printf '%s\n' "$@" | python3 "$TAGS" "$mode" "$tag" "$ROOT/$pkg"
  fi
}

# A selection that ended up empty: fine for a selection the profile made by
# itself (allow_empty), a failure when the caller named server files, tests or tags.
nothing_selected() {
  if (( ${allow_empty:-0} )); then
    log "$1"
    return 0
  fi
  log "$1: the selected tests were all left out (timing-sensitive suites run in timing-sweep)"
  return 1
}

# The caller's selection ([$1]: which one, for the log) ran at least one test
# in some batch; dry runs and automatic selections always pass.
selection_ran_something() {
  [[ -z "${selection_ran:-}" || -e "$selection_ran/ran" ]] && return 0
  log "the selection${1:+ $1} ran no test: the selected tests were all left out or matched nothing (timing-sensitive suites run in timing-sweep)"
  return 1
}

# Removes from array $1 (paths relative to package $2) the files whose
# library-level @Tags carry `timing`: with every test excluded a batch made
# of them would fail with "No tests ran" (exit 79).
drop_timing_suites() {
  local -n drop_files="$1"
  local pkg="$2" f
  (( ${timing_sweep:-0} )) && return 0
  (( ${#drop_files[@]} )) || return 0
  local -A whole=()
  local -a kept=() listed=()
  lines_into listed tagged_files library timing "$pkg" "${drop_files[@]}" || return 1
  for f in "${listed[@]}"; do whole["$f"]=1; done
  for f in "${drop_files[@]}"; do
    if [[ -n "${whole[$f]:-}" ]]; then
      log "skipping timing-sensitive suite (timing-sweep / pre-push / CI): $pkg/$f"
    else
      kept+=("$f")
    fi
  done
  drop_files=("${kept[@]}")
}

# Match literal tags in annotations and group/test arguments, including multiline lists.
test_declares_tag() {
  grep -zEq "(@Tags\\(|\\btags[[:space:]]*:)[[:space:]]*(const[[:space:]]+)?(\\[[^]]*)?['\"]$1['\"]" \
    "$2"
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
# A green run stores "<HEAD> <snapshot tree>" (per package, in the worktree's
# git dir); the next run on the same HEAD selects only what changed since
# that snapshot: the tests outside it were green there and nothing they reach
# changed. AFFECTED_FULL=1 ignores the stamp. Call affected_green after the
# selected tests passed.
affected_tests() {
  local -n selected="$1"
  local pkg="$2" list head s_head s_tree s_count base
  local model_enabled=0
  if [[ "$pkg" == packages/server && -d "${TENTURA_ENCODER_DIR:-}" ]]; then
    model_enabled=1
  fi
  local -a comparison=()
  if [[ -n "${ALLOY_GATE_BASE:-}" ]]; then
    if ! base="$(git -C "$ROOT" rev-parse --verify --quiet --end-of-options "${ALLOY_GATE_BASE}^{commit}")"; then
      log "ALLOY_GATE_BASE does not resolve to a commit: $ALLOY_GATE_BASE"
      return 1
    fi
    comparison=(--range-base "$base")
    affected_snapshot=""
  else
    # server-affected-db skips the server-fast files: its green proves less
    # than server-affected's, so it keeps its own stamp.
    affected_stamp="tentura-affected-green-${pkg//\//-}"
    [[ "$profile" != server-affected-db ]] || affected_stamp+="-db"
    # A model-free green cannot vouch for a later enabled run.
    (( ! model_enabled )) || affected_stamp+="-encoder"
    affected_stamp="$(git -C "$ROOT" rev-parse --git-path "$affected_stamp" 2>/dev/null || true)"
    [[ "$affected_stamp" == /* ]] || affected_stamp="$ROOT/$affected_stamp"
    head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
    affected_snapshot="$(python3 "$ROOT/scripts/affected_tests.py" --snapshot)"
    # No HEAD or no snapshot (not a git checkout): no stamp, full selection.
    if [[ -z "$head" || -z "$affected_snapshot" ]]; then
      affected_snapshot=""
    else
      affected_snapshot="$head $affected_snapshot"
    fi
    if [[ -n "$affected_snapshot" && -z "${AFFECTED_FULL:-}" && -z "${RUN_TESTS_EVIDENCE:-}" &&
       -f "$affected_stamp" ]] &&
      read -r s_head s_tree s_count < "$affected_stamp" && [[ "$s_head" == "$head" ]]; then
      if [[ "$affected_snapshot" == "$s_head $s_tree" && "$s_count" =~ ^[0-9]+$ ]]; then
        log "$pkg: nothing changed since the last green affected run (AFFECTED_FULL=1 reruns)"
        cached_executed="$s_count"
        selected=()
        return 0
      fi
      # A stamp without a count cannot vouch for the tree: select everything.
      if [[ "$affected_snapshot" != "$s_head $s_tree" ]]; then comparison=(--since "$s_tree"); fi
      log "$pkg: selecting only what changed since the last green affected run on this HEAD (AFFECTED_FULL=1 for all)"
    fi
  fi
  list="$(python3 "$ROOT/scripts/affected_tests.py" "$pkg" "${comparison[@]}")" || return "$?"
  selected=()
  local file
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    case "$file" in
      test/statement_search/n02_native_encoder_test.dart|test/statement_search/n03_ffi_queue_test.dart|\
      test/statement_search/i00_native_ci_test.dart|test/statement_search/i01_runtime_image_test.dart|\
      test/statement_search/i03_runtime_ci_test.dart|test/statement_search/v06_reference_scorecard_test.dart|\
      test/statement_search/v03_relevance_test.dart)
        if (( ! model_enabled )); then
          log "skipping $file: TENTURA_ENCODER_DIR is unavailable"
          continue
        fi ;;
    esac
    selected+=("$file")
  done <<< "$list"
}

affected_green() {
  (( dry_run )) && return 0
  [[ -n "$affected_snapshot" ]] || return 0
  printf '%s %s\n' "$affected_snapshot" "${cached_executed:-$(profile_executed)}" > "$affected_stamp"
}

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
  local head snap s_head s_tree s_time s_count age ttl
  head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || return 1
  snap="$(python3 "$ROOT/scripts/affected_tests.py" --snapshot 2>/dev/null)" || return 1
  [[ -n "$head" && -n "$snap" ]] || return 1
  green_key="$head $snap"
  green_stamp="$(git -C "$ROOT" rev-parse --git-path "tentura-green-$profile" 2>/dev/null)" || return 1
  [[ "$green_stamp" == /* ]] || green_stamp="$ROOT/$green_stamp"
  [[ -f "$green_stamp" ]] && read -r s_head s_tree s_time s_count < "$green_stamp" || return 1
  [[ "$s_head $s_tree" == "$green_key" && "$s_time" =~ ^[0-9]+$ && "$s_count" =~ ^[0-9]+$ ]] || return 1
  age=$(( $(date +%s) - s_time ))
  ttl=$(( ${RUN_TESTS_GREEN_TTL_MIN:-240} * 60 ))
  (( age >= 0 && age <= ttl )) || return 1
  log "$profile: passed on this exact tree $(( age / 60 )) min ago; not run again (RUN_TESTS_FRESH=1 reruns)"
  printf 'ALLOY_EVIDENCE component=%s executed=%s cached=stamp\n' "$profile" "$s_count" >&2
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
  { printf '%s %s %s\n' "$green_key" "$(date +%s)" "$(profile_executed)" > "$green_stamp"; } 2>/dev/null || true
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
  local -a x; exclusion_args x perf load
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 30m dart test -j "$j" "${x[@]}" "${test_options[@]}" -- "$@")
}

server_files() {
  local -a files=() args=("$@")
  local f
  drop_timing_suites args packages/server || return 1
  set -- "${args[@]}"
  # perf and load suites are manual measurements on an idle machine (see the
  # header), timing suites run in timing-sweep: an affected-tests selection
  # must not pull them into a gate.
  for f in "$@"; do
    server_manual_suite "$f" || files+=("$f")
  done
  (( ${#files[@]} > 0 )) || { nothing_selected "no server test files"; return; }
  # mr-tagged files must not share the run with others: split them out.
  # rss-isolated files (RSS-growth bound) run one by one, after the shared run.
  # A wide affected selection can include both suites. Use each suite's
  # measured concurrency instead of sharing the lower targeted-file cap.
  local -a mr=() rest=() isolated=() unit=() multi_connection=() model_free=()
  local rc=0
  for f in "${files[@]}"; do
    if [[ -n "${TENTURA_ENCODER_DIR:-}" ]]; then
      case "$f" in
        test/statement_search/l04_field_api_pg_test.dart|test/statement_search/l05_forward_api_pg_test.dart)
          model_free+=("$f")
          continue ;;
      esac
    fi
    if grep -qE "['\"]mr['\"]" "$ROOT/packages/server/$f" 2>/dev/null; then mr+=("$f")
    elif server_header_has_tag rss-isolated "$f"; then isolated+=("$f")
    elif [[ "$profile" == server-affected* ]]; then
      if test_declares_tag multi-connection "$ROOT/packages/server/$f"; then multi_connection+=("$f")
      elif test_declares_tag pg "$ROOT/packages/server/$f" || server_header_has_tag toolchain "$f"; then rest+=("$f")
      else unit+=("$f"); fi
    else rest+=("$f"); fi
  done
  if [[ "$profile" == server-affected* ]]; then
    order_longest_first unit
    order_longest_first rest
    order_longest_first model_free
    order_longest_first multi_connection
  fi
  if (( ${#unit[@]} > 0 )); then
    server_file_chunks "$(concurrency server-unit)" "${unit[@]}" || merge_test_failure rc "$?"
  fi
  local budget=server-files
  if [[ "$profile" == server-affected* ]]; then budget=server-pg; fi
  if (( ${#rest[@]} > 0 )); then
    server_file_chunks "$(concurrency "$budget")" "${rest[@]}" || merge_test_failure rc "$?"
  fi
  if (( ${#model_free[@]} > 0 )); then
    # These API suites verify independence from the mount. Unset it only for
    # their Dart process, not for model suites selected in the same profile.
    (unset TENTURA_ENCODER_DIR; server_file_chunks "$(concurrency "$budget")" "${model_free[@]}") || merge_test_failure rc "$?"
  fi
  if (( ${#multi_connection[@]} > 0 )); then
    (test_lane=shared-instance; server_file_chunks "$(concurrency multi-connection)" "${multi_connection[@]}") || merge_test_failure rc "$?"
  fi
  local -a x; exclusion_args x perf load
  if (( ${#mr[@]} > 0 )); then
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      test_lane=shared-instance run_chunked 30m dart test "${test_options[@]}" -j 1 "${x[@]}" -- "${mr[@]}") || merge_test_failure rc "$?"
  fi
  for f in "${isolated[@]}"; do
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      test_lane=shared-instance run 10m dart test "${test_options[@]}" -j 1 "${x[@]}" "$f") || merge_test_failure rc "$?"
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
  local test_lane=cpu
  local j; j="$(concurrency server-unit)"
  # toolchain suites re-run the analyzer gates; server-gates runs those directly.
  local -a files=("$@") x
  if (( $# == 0 )); then lines_into files server_files_without_tags pg toolchain || return 1; fi
  drop_timing_suites files packages/server || return 1
  (( ${#files[@]} > 0 )) || { nothing_selected "no server unit test files"; return; }
  exclusion_args x pg toolchain
  (cd "$ROOT/packages/server" && \
    run_chunked 25m dart test -j "$j" "${x[@]}" -- "${files[@]}")
}

# The server-fast files: non-pg architecture and release configuration tests.
# Fails when discovery fails or finds none: server-affected-db leaves these
# files to server-fast, so an empty list must never pass as "nothing to run".
server_fast_files() {
  local f n=0
  local -a all=()
  lines_into all server_files_without_tags pg || { log "server-fast: test discovery failed"; return 1; }
  for f in "${all[@]}"; do
    case "$f" in
      test/architecture/*|test/client_release_configuration_test.dart)
        echo "$f"; n=$((n + 1)) ;;
    esac
  done
  (( n > 0 )) || { log "server-fast: discovery found no architecture tests"; return 1; }
}

server_fast() {
  local test_lane=cpu j
  j="$(concurrency server-unit)"
  local -a files=() x
  lines_into files server_fast_files || return 1
  drop_timing_suites files packages/server || return 1
  exclusion_args x
  # 143 s when idle; 8 min leaves room for a cold compile under load, since a
  # timed-out run is an INCOMPLETE (124) red the landing gate never excuses.
  (cd "$ROOT/packages/server" && unset TENTURA_PG_TESTS_REQUIRED &&
    run_chunked 8m dart test -j "$j" "${x[@]}" -- "${files[@]}")
}

gates() {
  local pkg="$1" ran=0
  (cd "$ROOT" && run 2m python3 scripts/check_cross_package_imports.py) || return
  ran=$((ran + 1))
  (cd "$ROOT" && run 10m bash scripts/check-analysis.sh "$pkg") || return
  ran=$((ran + 1))
  # #808: warns (never fails) when a Flutter upgrade should re-test
  # multi-threaded skwasm.
  if [[ "$pkg" == packages/client ]]; then
    (cd "$ROOT" && bash scripts/check_skwasm_single_thread.sh) || return
    ran=$((ran + 1))
    # #746: warns (never fails) when a Flutter upgrade should re-check the
    # flutter#195316 patch in Dockerfile.builder.
    (cd "$ROOT" && bash scripts/check_flutter_semantics_patch.sh)
    ran=$((ran + 1))
  fi
  # Alloy's batch gate wants positive evidence that checks ran; the gates
  # print no test summary, so report the count (docs/plans/gate-batching.md).
  printf 'ALLOY_GATE_CHECKS=%d\n' "$ran"
}

server_pg() {
  local test_lane=shared-instance
  local j; j="$(concurrency server-pg)"
  # A file whose library-level @Tags has mr is excluded whole by -x mr
  # (server_mr runs it); passing it anyway makes a chunk made only of such
  # files fail with "No tests ran".
  local -a files=() isolated=() all=() f; lines_into all server_test_files --tag pg || return 1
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
  local -a x; exclusion_args x mr perf load
  drop_timing_suites files packages/server || return 1
  drop_timing_suites isolated packages/server || return 1
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 40m dart test -j "$j" --tags pg "${x[@]}" -- "${files[@]}") || rc=1
  for f in "${isolated[@]}"; do
    (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
      run 10m dart test -j 1 --tags pg "${x[@]}" "$f") || rc=1
  done
  return "$rc"
}

server_mr() {
  local test_lane=shared-instance j
  j="$(concurrency server-mr)"
  local -a files=() all=() f; lines_into all server_test_files --tag mr || return 1
  for f in "${all[@]}"; do
    server_manual_suite "$f" || files+=("$f")
  done
  local -a x; exclusion_args x perf load
  drop_timing_suites files packages/server || return 1
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 45m dart test -j "$j" --tags mr "${x[@]}" -- "${files[@]}")
}

client_flutter() {
  local j; local -a x; j="$(concurrency client)"
  exclusion_args x
  (cd "$ROOT/packages/client" && run 60m flutter test -j "$j" \
    --no-pub --dart-define=ENV=test --dart-define-from-file=env/test.env \
    "${x[@]}" "${test_options[@]}" "$@")
}

# Bead runs (ALLOY_REFUSE_BROWSER set) never start a browser or native runner:
# the paths are reported on one BROWSER-REFUSED line, after expansion.
refuse_browser() {
  [[ -n "${ALLOY_REFUSE_BROWSER:-}" ]] || return 1
  (( $# )) || return 0
  printf 'BROWSER-REFUSED: %s\n' "$*" >&2
}

client_run() {
  local test_lane=cpu
  # This browser-only regression needs trusted CDP input, provided by its
  # runner. Keep it in the selection, but execute it outside the VM batch.
  local native_test="test/features/constellation/constellation_overlapping_dot_browser_touch_test.dart"
  local native_runner="test/support/browser/run_overlapping_dot_touch.mjs"
  # This source audit cold-links the app with the analyzer. Keep it out of
  # the parallel VM batch so other Flutter tests cannot starve its deadline.
  local audit_test="test/l10n/badge_localization_cleanup_test.dart"
  local di_test="test/app/di/posts_dependency_codegen_test.dart"
  local native=0 regenerate=0 rc=0 f
  local -a files=("$@") audit=() vm=() cpu=() exclusive=()
  if (( $# == 0 )); then
    (( ${#test_options[@]} > 0 )) || native=1
    mapfile -d '' -t files < <(cd "$ROOT/packages/client" && find test -type f -name '*_test.dart' -print0 | LC_ALL=C sort -z)
  fi
  if [[ -n "${ALLOY_REFUSE_BROWSER:-}" ]]; then
    local -a kept=() refused=()
    for f in "${files[@]}"; do
      if [[ "$f" == "$native_test" ]]; then refused+=("$f"); else kept+=("$f"); fi
    done
    native=0
    refuse_browser "${refused[@]}"
    files=("${kept[@]}")
    if (( ${#refused[@]} > 0 && ${#files[@]} == 0 )); then
      log "refused: no test is left to run (browser tests are refused under ALLOY_REFUSE_BROWSER)"
      return 1
    fi
  fi
  local listed=${#files[@]}
  drop_timing_suites files packages/client || return 1
  if (( listed > 0 && ${#files[@]} == 0 )); then
    nothing_selected "no client test files"
    return
  fi
  for f in "${files[@]}"; do
    if [[ "$f" == "$di_test" ]]; then regenerate=1; fi
    if [[ "$f" == "$native_test" ]]; then
      if [[ -z "${ALLOY_REFUSE_BROWSER:-}" ]]; then (( $# == 0 )) || native=1; fi
    elif [[ "$f" == "$audit_test" ]] && (( ${#test_options[@]} == 0 )); then
      # Do not split explicit Flutter filters or shards across invocations.
      audit=("$f")
    else
      vm+=("$f")
      # Generated CI bundles can import a pg suite without repeating its tag.
      if [[ "$f" == test/_bundle/* ]] || test_declares_tag pg "$ROOT/packages/client/$f"; then exclusive+=("$f")
      else cpu+=("$f")
      fi
    fi
  done
  # Match CI's codegen setup before Flutter loads any tests. The DI test's
  # read-only build also verifies transitive outputs, including Ferry's.
  if (( regenerate )); then
    (cd "$ROOT/packages/client" && run 5m dart run build_runner build -d) || return "$?"
  fi
  if (( ${#audit[@]} )); then
    client_flutter "${audit[@]}" || rc=1
  fi
  if [[ "$profile" == client-files ]] && (( ${#exclusive[@]} )); then
    # Keep explicit filters and shards within one Flutter invocation.
    test_lane= client_flutter "${vm[@]}" || rc=1
    exclusive=()
  elif (( ${#cpu[@]} > 0 || ${#files[@]} == 0 )); then
    client_flutter "${cpu[@]}" || rc=1
  fi
  if (( native )); then
    (cd "$ROOT/packages/client" && run 8m node "$native_runner") || rc=1
  fi
  if (( ${#exclusive[@]} )); then
    # This batch needs both Flutter tooling and the shared PostgreSQL instance.
    # The stage barrier also applies when the recorder owns both outer locks.
    if [[ -n "${shared_done:-}" ]]; then cat <&"$shared_done" || return; fi
    test_lane= client_flutter "${exclusive[@]}" || rc=1
  fi
  return "$rc"
}

# Only the timing-tagged tests, serially and alone (exclusive lane, -j 1):
# their verdicts depend on wall-clock time, so nothing else may load the
# machine. Server suites (Postgres and MeritRank required) first, then the
# client's VM suites, then its browser-only suites in Chrome. A file
# qualifies when it declares the tag at library, group or test level
# (scripts/test_tags.py); `--tags timing` runs only the tagged tests in it.
# Optional arguments: repo-relative paths (files or directories) to narrow it.
timing_sweep_files() {
  local -n sweep_out="$1"
  local pkg="$2" f
  local -a candidates=()
  if (( ${#sweep_paths[@]} )); then
    for f in "${sweep_paths[@]}"; do
      [[ "$f" == "$pkg"/* ]] || continue
      f="${f#"$pkg"/}"
      if [[ -d "$ROOT/$pkg/$f" ]]; then
        mapfile -t -O "${#candidates[@]}" candidates < <(cd "$ROOT/$pkg" && find "$f" -type f -name '*_test.dart' | LC_ALL=C sort)
      else
        candidates+=("$f")
      fi
    done
  else
    mapfile -t candidates < <(cd "$ROOT/$pkg" && find test -type f -name '*_test.dart' -not -path 'test/_bundle/*' | LC_ALL=C sort)
  fi
  (( ${#candidates[@]} )) || { sweep_out=(); return 0; }
  lines_into sweep_out tagged_files declares timing "$pkg" "${candidates[@]}"
}

timing_sweep_server() {
  local -a files=() x
  timing_sweep_files files packages/server || return 1
  (( ${#files[@]} > 0 )) || { log "timing-sweep: no server timing tests"; return 0; }
  sweep_selected=1
  exclusion_args x perf load
  (cd "$ROOT/packages/server" && export TENTURA_PG_TESTS_REQUIRED=1 && \
    run_chunked 60m dart test -j 1 --tags timing "${x[@]}" -- "${files[@]}")
}

timing_sweep_client() {
  local -a files=() vm=() browser=() web=()
  local -A is_browser=()
  local f rc=0
  timing_sweep_files files packages/client || return 1
  (( ${#files[@]} > 0 )) || { log "timing-sweep: no client timing tests"; return 0; }
  sweep_selected=1
  # @TestOn('browser') suites are skipped on the VM: run them in Chrome.
  lines_into web tagged_files browser "" packages/client "${files[@]}" || return 1
  for f in "${web[@]}"; do is_browser["$f"]=1; done
  for f in "${files[@]}"; do
    if [[ -n "${is_browser[$f]:-}" ]]; then browser+=("$f"); else vm+=("$f"); fi
  done
  if (( ${#vm[@]} )); then
    (force_j=1; client_flutter --tags timing "${vm[@]}") || rc=1
  fi
  if (( ${#browser[@]} )) && refuse_browser "${browser[@]}"; then
    :
  elif (( ${#browser[@]} )); then
    (force_j=1; client_flutter --platform chrome --tags timing "${browser[@]}") || rc=1
  fi
  return "$rc"
}

timing_sweep() {
  local test_lane= rc=0 sweep_selected=0
  timing_sweep_server || rc=1
  timing_sweep_client || rc=1
  if (( ! sweep_selected )); then
    log "timing-sweep selected no timing tests"
    return 1
  fi
  return "$rc"
}

parse_file_args() {
  local package_dir="$ROOT/packages/${profile%%-*}" path resolved file fd find_pid
  local package_prefix="packages/${profile%%-*}/"
  while (( $# )); do
    path="$1"; shift
    if [[ "$profile" == server-files ]]; then
      if [[ ( "$path" == --plain-name || "$path" == -N ) && $# -gt 0 ]]; then
        path="--plain-name=$1"; shift
      elif [[ "$path" == -N?* ]]; then
        path="${path#-N}"; path="--plain-name=${path#=}"
      fi
      if [[ "$path" == --plain-name=* ]]; then
        plain_names+=("$path")
        if (( ${#plain_names[@]} > 1 )); then continue; fi
        name_index=${#test_options[@]}
      fi
    fi
    case "$path" in
      --exclude-tags|--exclude-tag|-x)
        # Folded into the profile's one exclusion selector (exclusion_args).
        if (( $# )); then caller_exclusions+=("$1"); shift; fi
        continue ;;
      --exclude-tags=*|--exclude-tag=*|-x=*) caller_exclusions+=("${path#*=}"); continue ;;
      -x?*) caller_exclusions+=("${path#-x}"); continue ;;
      --tags|--tag|-t|--tags=*|--tag=*|-t=*|-t?*)
        local selection
        case "$path" in
          *=*) selection="${path#*=}" ;;
          -t?*) selection="${path#-t}" ;;
          *) selection="${1:-}" ;;
        esac
        if [[ "$selection" =~ (^|[^[:alnum:]_-])timing($|[^[:alnum:]_-]) ]]; then
          printf 'malformed command: timing-tagged tests run only in the timing-sweep profile (scripts/run_tests.sh timing-sweep [paths])\n' >&2
          exit 2
        fi
        ;;&
      --plain-name|-N|--name|--tags|--tag|-t|--platform|-p|\
      --concurrency|-j|--timeout|--reporter|-r|--file-reporter|\
      --test-randomize-ordering-seed|--total-shards|--shard-index|-n)
        if [[ -n "${ALLOY_REFUSE_BROWSER:-}" && ( "$path" == --platform || "$path" == -p ) && "${1:-}" == chrome ]]; then
          printf 'refused: %s chrome starts a browser (ALLOY_REFUSE_BROWSER)\n' "$path" >&2
          exit 2
        fi
        test_options+=("$path")
        if (( $# )); then test_options+=("$1"); shift; fi
        continue ;;
      --) continue ;;
      -*) test_options+=("$path"); continue ;;
    esac
    # Keep runner selection package-relative even when callers use paths
    # copied from a repository diff.
    path="${path#"$package_prefix"}"
    resolved="$path"
    [[ "$path" == /* ]] || resolved="$package_dir/$path"
    if [[ ! -e "$resolved" ]]; then
      # The caller's shell expands globs from the repo root, not the package.
      # Feed absolute matches back through normal path validation and routing.
      if [[ "$profile" == server-files && "$path" != /* && "$path" == *'*'*.dart ]]; then
        local -a matches
        mapfile -t matches < <(compgen -G "$resolved" | LC_ALL=C sort)
        if (( ${#matches[@]} )); then
          set -- "${matches[@]}" "$@"
          continue
        fi
      fi
      printf 'malformed command: test path not found: %s\n' "$path" >&2
      exit 2
    fi
    paths_requested=1
    # Tag and browser routing use paths relative to the package.
    if [[ "$path" == /* || -d "$resolved" ]]; then
      path="$(realpath --relative-to="$package_dir" -- "$resolved")"
    fi
    if [[ -d "$resolved" ]]; then
      [[ "$path" != . ]] || path=""
      exec {fd}< <(cd "$package_dir" && find "./$path" -type f -name '*_test.dart' -print0 | LC_ALL=C sort -z)
      find_pid=$!
      while IFS= read -r -d '' -u "$fd" file; do
        test_paths+=("${file#./}")
      done
      exec {fd}<&-
      wait "$find_pid"
    else
      test_paths+=("$path")
    fi
  done
}

run_profile() (
  profile="$1"; shift
  local -a plain_names=()
  local name_index
  test_paths=() test_options=() caller_exclusions=() sweep_paths=() paths_requested=0
  if [[ "$profile" == client-files || "$profile" == server-files ]]; then
    parse_file_args "$@"
  fi
  timing_sweep=0 allow_empty=1
  if [[ "$profile" == timing-sweep ]]; then
    timing_sweep=1 sweep_paths=("$@")
    local path
    for path in "${sweep_paths[@]}"; do
      [[ "$path" == packages/server/* || "$path" == packages/client/* ]] && [[ -e "$ROOT/$path" ]] || {
        printf 'malformed command: timing-sweep takes existing repo-relative paths under packages/server or packages/client: %s\n' "$path" >&2
        exit 2
      }
    done
  fi
  # Only a batch the profile selected by itself may come out empty (exit 79,
  # or every file dropped as timing-only). Explicit server files, name/tag
  # selections and the sweep must run something.
  if [[ "$profile" == server-files ]] || (( timing_sweep || ${#plain_names[@]} )) ||
     [[ " ${test_options[*]} " =~ \ (--name|-n|-N|--plain-name|--tags?|-t)(\ |=) ||
        " ${test_options[*]} " =~ \ -[nNt][^\ ] ]]; then
    allow_empty=0
  fi
  if green_hit; then exit 0; fi

  local profile_dir selection_ran= retrying=0
  if (( ! dry_run )); then
    profile_dir="$(mktemp -d "${TMPDIR:-/tmp}/run-tests-selection.XXXXXX")" || exit 1
    trap finish_profile EXIT
    : > "$profile_dir/counts" || exit 1
    # A caller selection must run at least one test across all its batches.
    if (( ! allow_empty && ! timing_sweep )); then selection_ran="$profile_dir"; fi
  fi

  case "$profile" in
    server-files)
      # Dart ANDs repeated plain names. Run them separately so even one
      # unmatched name fails the selection rather than disappearing in an OR.
      if (( ${#plain_names[@]} < 2 )); then
        server_files "${test_paths[@]}"
      else
        local name rc=0
        for name in "${plain_names[@]}"; do
          test_options[name_index]="$name"
          if [[ -n "$selection_ran" ]]; then rm -f -- "$selection_ran/ran"; fi
          server_files "${test_paths[@]}" && selection_ran_something "$name" || rc=1
        done
        exit "$rc"
      fi
      ;;
    server-affected) affected_tests t packages/server && run_gate server_files "${t[@]}" && affected_green ;;
    server-affected-db)
      # The landing gate runs server-fast as its own check before this one:
      # together they run every file server-affected selects, and a broken
      # architecture rule fails the gate in minutes instead of after the
      # Postgres suites.
      affected_tests t packages/server || exit "$?"
      local -A fast=()
      local f
      local -a rest=() fast_files=()
      lines_into fast_files server_fast_files || exit 1
      for f in "${fast_files[@]}"; do fast["$f"]=1; done
      for f in "${t[@]}"; do [[ -n "${fast[$f]:-}" ]] || rest+=("$f"); done
      log "server-affected-db: $(( ${#t[@]} - ${#rest[@]} )) server-fast files left to server-fast"
      run_gate server_files "${rest[@]}" && affected_green
      ;;
    server-unit) run_gate server_unit ;;
    server-fast) server_fast ;;
    server-pg) server_pg ;;
    server-mr) server_mr ;;
    server-gates) gates packages/server ;;
    client-gates) local test_lane=cpu; gates packages/client ;;
    server-regression)
      gates packages/server && server_unit && server_pg || exit "$?"
      if touches_mr_area; then server_mr; else log "server-mr skipped: no Field/visibility/trust change"; fi
      ;;
    client-files)
      if (( ! paths_requested || ${#test_paths[@]} > 0 )); then
        client_run "${test_paths[@]}"
      fi
      ;;
    client-fast)
      local dir
      for dir in test/architecture test/l10n; do
        if [[ -d "$ROOT/packages/client/$dir" ]]; then parse_file_args "$dir"; fi
      done
      if (( ${#test_paths[@]} > 0 )); then client_run "${test_paths[@]}"; fi
      ;;
    client-affected)
      affected_tests t packages/client || exit "$?"
      if (( ${#t[@]} == 0 )); then log "no affected client tests"; else run_gate client_run "${t[@]}" || exit "$?"; fi
      affected_green
      ;;
    client-all) client_run ;;
    timing-sweep) timing_sweep ;;
    *) log "unknown profile: $profile"; exit 2 ;;
  esac
  profile_rc=$?
  if [[ -n "$selection_ran" ]]; then
    (( profile_rc )) || selection_ran_something || profile_rc=1
  fi
  # Cache only a profile that passed; keep the failing status otherwise.
  if (( profile_rc == 0 )); then green_store; fi
  exit "$profile_rc"
)

# Isolate each profile's options and affected snapshot. Keep the child PID to
# forward cancellation while waiting for its result.
run_serial() {
  run_profile "$@" <&0 &
  local child="$!"
  trap 'kill -TERM "$child" 2>/dev/null || true' INT TERM
  local rc=0
  wait "$child" || rc=$?
  trap - INT TERM
  return "$rc"
}

run_cpu_stage() {
  local rc=0 cpu_profile
  for cpu_profile in "$@"; do
    run_serial "$cpu_profile" || rc=$?
  done
  return "$rc"
}

run_stages() {
  local stage=0 rc=0 shared cpu pair count shared_done=""
  while (( $# )); do
    stage=$((stage + 1))
    count=1
    pair="$1+${2:-}"
    if [[ "${OVERLAP_ALLOW_MATRIX[$pair]:-}" == 1 ]]; then
      count=2
      if [[ "${OVERLAP_ALLOW_MATRIX[$pair+${3:-}]:-}" == 1 ]]; then count=3; fi
    fi
    if (( count > 1 )); then
      log "stage $stage concurrent: ${*:1:count}"
      if (( dry_run )); then
        # Keep the displayed commands deterministic without starting suites.
        run_serial "$1" || rc=$?
        run_cpu_stage "${@:2:count-1}" || rc=$?
      else
        # Only the shared profile owns the pipe's writer. Its output still
        # goes to the normal stdout, so EOF marks the end of the profile.
        { exec {shared_done}< <(run_profile "$1" >&3 3>&-); shared=$!; } 3>&1
        run_cpu_stage "${@:2:count-1}" <&0 & cpu=$!
        exec {shared_done}<&-
        shared_done=""
        trap 'kill -TERM "$shared" "$cpu" 2>/dev/null || true' INT TERM
        wait "$shared" || rc=$?
        wait "$cpu" || rc=$?
        trap - INT TERM
      fi
    else
      log "stage $stage serial: $1"
      if [[ "$1" == client-files || "$1" == server-files || "$1" == timing-sweep ]]; then
        run_serial "$@" || rc=$?
        break
      fi
      run_serial "$1" || rc=$?
    fi
    shift "$count"
  done
  return "$rc"
}

run_stages "$@"
