#!/usr/bin/env bash
#
# Local/agent test launcher with hang timeout and leftover cleanup.
#
# Do not use in CI — GitHub jobs already run in ephemeral containers.
# Use for every local `flutter test` / `dart test` / `dart analyze` /
# `check-custom-lints.sh` invocation (see AGENTS.md).
#
# Why a detached reaper: Cursor/Claude/Codex often SIGKILL the wrapper
# bash. EXIT traps do not run on SIGKILL. The reaper lives in its own
# session, watches the wrapper PID, then kills tagged descendants and
# drops unreferenced test kernels and Flutter scratch directories,
# and stale disposable `tentura_test_*` Postgres databases
# (in `postgres-test` those sit on its tmpfs and count as RAM).
#
# Preserves: Flutter web compilers (`--target=dartdevc`) and their artifacts,
# tentura-server, Serena language-server, Chrome, Cursor.
#
# Test temp files never touch the disk. Every test file compiles to a full
# kernel (client ~184 MB, server ~20-25 MB): a full client run writes ~220 GB
# of them (each deleted right after its test), a server `dart test` call keeps
# all of its kernels until it exits. When TMPDIR is unset the run uses the
# per-user runtime tmpfs ($XDG_RUNTIME_DIR, no usrquota), then /tmp, whichever
# first has TENTURA_TEST_TMP_MIN_MB free (default 3072); if neither has, the
# run refuses to start rather than fall back to disk. scripts/run_tests.sh
# keeps server runs within that by running big file lists in chunks. The
# wrapper batches pool-size-one PostgreSQL runs (also CI's `env
# TENTURA_TEST_PG_POOL_SIZE=1 dart test --tags pg ...` without paths, given
# CI's file selector) and uses that selector for the serial multi-connection
# PostgreSQL check.
# Every `dart test` / `flutter test` it runs, also nested ones (`env X=1 ...`,
# `bash -c '...'`, scripts: scripts/test_runner_shims on PATH), excludes the
# `timing` tag unless scripts/run_tests.sh timing-sweep launched it.
# Scoped runs use a subdirectory of the selected TMPDIR, even when it was
# supplied by the caller. Their sweeps stay within that lane. Dart tests
# always get a private workspace so flat sweeps from older checkouts cannot
# remove an active compiler kernel from a shared TMPDIR.
#
# TENTURA_TEST_LANE selects the cpu or shared-instance queue. Unclassified
# commands take both locks, never holding one while waiting for the other.
# TENTURA_TEST_LOCK overrides the queue path;
# TENTURA_TEST_LOCK=off or --no-lock skips it. Nested runs inherit the lock.
#
# Usage:
#   scripts/run_with_test_cleanup.sh [--timeout 45m] [--no-lock] -- flutter test ...
#   scripts/run_with_test_cleanup.sh --inactivity 10m -- flutter test ...
#   (no output for that long = a hang; default 10m: long enough for a cold
#   bundle compile under load, short enough to catch a stuck test file)
#   TEST_INACTIVITY_TIMEOUT=0 scripts/run_with_test_cleanup.sh -- dart test
#   scripts/run_with_test_cleanup.sh --sweep-only
#   cd packages/client && ../../scripts/run_with_test_cleanup.sh -- \
#     flutter test --dart-define=ENV=test --dart-define-from-file=env/test.env

set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "${SELF%/*}/.." && pwd -P)"

# Flutter client tests expect packages/client as cwd (env/test.env, test/ paths).
maybe_cd_packages_client_for_flutter_test() {
  local -n _cmd=$1
  ((${#_cmd[@]} >= 2)) || return 0
  [[ "${_cmd[0]}" == flutter && "${_cmd[1]}" == test ]] || return 0
  [[ "$(pwd -P)" == "$REPO_ROOT" ]] || return 0
  [[ -f packages/client/pubspec.yaml && -f packages/client/env/test.env ]] || return 0
  log "flutter test from repo root: using packages/client as cwd"
  cd packages/client
}
# Analyzer plugins write generated packages into their state directory. The
# default ~/.dartServer can be read-only in agent sandboxes; use the writable
# cache already used by this launcher, while preserving explicit SDK overrides.
export ANALYZER_STATE_LOCATION_OVERRIDE="${ANALYZER_STATE_LOCATION_OVERRIDE:-${XDG_CACHE_HOME:-$HOME/.cache}/tentura/analyzer}"
# A RAM-backed (tmpfs) directory with at least TENTURA_TEST_TMP_MIN_MB free.
pick_ram_tmpdir() {
  local min_mb="${TENTURA_TEST_TMP_MIN_MB:-3072}" base free_mb
  for base in "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" /tmp; do
    [[ -d "$base" && -w "$base" ]] || continue
    [[ "$(stat -f -c %T "$base" 2>/dev/null)" == "tmpfs" ]] || continue
    free_mb="$(df --output=avail -m "$base" 2>/dev/null | tail -1 | tr -d ' ')"
    [[ -n "$free_mb" && "$free_mb" -ge "$min_mb" ]] || continue
    echo "$base/tentura-test-tmp"
    return 0
  done
  return 1
}

configure_workspace() {
  case "${TENTURA_TEST_LANE:-}" in
    ""|cpu|shared-instance) ;;
    *) log "unknown test lane: $TENTURA_TEST_LANE"; exit 2 ;;
  esac
  if [[ -z "${TMPDIR+x}" && -n "${CI:-}" ]]; then
    # Ephemeral CI runners: their /tmp is fine, whatever backs it.
    export TMPDIR=/tmp/tentura-test-tmp
    mkdir -p "$TMPDIR"
  elif [[ -z "${TMPDIR+x}" ]]; then
    if ! TMPDIR="$(pick_ram_tmpdir)"; then
      log "no tmpfs with ${TENTURA_TEST_TMP_MIN_MB:-3072} MB free (\$XDG_RUNTIME_DIR, /tmp); refusing to put test kernels on disk. Free RAM-backed space or set TMPDIR explicitly."
      exit 75
    fi
    export TMPDIR
    mkdir -p "$TMPDIR"
  fi
  if [[ -n "${TENTURA_TEST_LANE:-}" ]]; then
    local directory="tentura-test-$TENTURA_TEST_LANE"
    if [[ "${TMPDIR%/}" != */"$directory" ]]; then
      export TMPDIR="${TMPDIR%/}/$directory"
    fi
  fi
  STATE_ROOT="${TMPDIR:-/tmp}/tentura-test-cleanup"
}

# Postgres under test: the RAM-backed `postgres-test` container
# (compose.dev.yaml, 127.0.0.1:5433) whenever it runs. pg suites clone and
# migrate a database per test; against the persistent `postgres` that wrote
# ~230 GB/day to the SSD (2026-11). Applies only when the caller named no
# target: perf scripts that set POSTGRES_HOST/PORT/DBNAME (tentura_perfsynth
# and its copies live in `postgres`) keep theirs. TENTURA_TEST_PG=shared
# opts out. Nested wrapped runs inherit the choice through the environment.
select_postgres_target() {
  if [[ "${TENTURA_TEST_LANE:-}" != cpu && "${TENTURA_TEST_PG:-}" != shared &&
      -z "${POSTGRES_HOST:-}${POSTGRES_PORT:-}${POSTGRES_DBNAME:-}" ]] &&
     [[ "$(docker inspect -f '{{.State.Running}}' postgres-test 2>/dev/null)" == true ]]; then
    export POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=5433
  fi
}
DEFAULT_TIMEOUT="45m"
KILL_AFTER="15s"

log() { printf '[test-cleanup] %s\n' "$*" >&2; }

usage() {
  sed -n '2,41p' "$SELF" | sed 's/^# \?//'
  exit 2
}

# Tagged processes carry TENTURA_TEST_CLEANUP_RUN=<id> in environ.
list_tagged_pids() {
  local run_id="$1"
  python3 - "$run_id" <<'PY'
import os, pathlib, sys
needle = f"TENTURA_TEST_CLEANUP_RUN={sys.argv[1]}".encode()
lane_tmp = os.fsencode("TMPDIR=" + os.environ["TMPDIR"]) if os.environ.get("TENTURA_TEST_LANE") else None
for p in pathlib.Path("/proc").iterdir():
    if not p.name.isdigit():
        continue
    try:
        env = (p / "environ").read_bytes()
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        continue
    entries = env.split(b"\0")
    if needle in entries and (lane_tmp is None or lane_tmp in entries):
        print(p.name)
PY
}

pid_pgid() {
  python3 - "$1" <<'PY'
import pathlib, sys
pid = sys.argv[1]
try:
    st = (pathlib.Path("/proc") / pid / "stat").read_text()
except (FileNotFoundError, PermissionError):
    raise SystemExit(0)
# comm may contain spaces/parentheses; pgid is field 5 after the last ")"
rest = st[st.rfind(")") + 1 :].split()
print(rest[2])  # pgrp
PY
}

kill_pgid() {
  local sig="$1" pgid="$2"
  [[ -n "$pgid" && "$pgid" != "0" && "$pgid" != "1" ]] || return 0
  kill "-$sig" -- "-$pgid" 2>/dev/null || true
}

kill_tagged_tree() {
  local run_id="$1" pid pgid
  local -A seen=()
  while read -r pid; do
    [[ -n "$pid" ]] || continue
    pgid="$(pid_pgid "$pid" || true)"
    [[ -n "$pgid" ]] || continue
    seen["$pgid"]=1
  done < <(list_tagged_pids "$run_id" || true)
  local g
  if ((${#seen[@]})); then
    for g in "${!seen[@]}"; do
      kill_pgid TERM "$g"
    done
    sleep 2
    for g in "${!seen[@]}"; do
      kill_pgid KILL "$g"
    done
  fi
  while read -r pid; do
    [[ -n "$pid" ]] || continue
    kill -KILL "$pid" 2>/dev/null || true
  done < <(list_tagged_pids "$run_id" || true)
}

# Orphans from a previous SIGKILL'd agent. Do not key off ppid==1:
# systemd user sessions reparent to a subreaper (not PID 1). A live
# tester/compiler is a child of Flutter tooling or Dart's test runner; after
# the runner dies it is not. Never touch `--target=dartdevc` (web `flutter run`).
kill_orphan_testers() {
  python3 - <<'PY'
import os, pathlib, signal, time

def cmd(pid: str) -> bytes:
    try:
        return (pathlib.Path("/proc") / pid / "cmdline").read_bytes()
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        return b""

def ppid_of(pid: str) -> int:
    try:
        st = (pathlib.Path("/proc") / pid / "stat").read_text()
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        return 0
    rest = st[st.rfind(")") + 1 :].split()
    return int(rest[1])

def is_web_compiler(blob: bytes) -> bool:
    return b"--target=dartdevc" in blob

def owned_by_test_runner(pid: str) -> bool:
    # Parent ownership does not depend on wrapper tags or a shared TMPDIR.
    args = cmd(str(ppid_of(pid))).split(b"\0")
    return any(
        b"flutter_tools.snapshot" in arg
        or arg.endswith(b"/bin/test.dart")
        or b"/pub/bin/test/test.dart" in arg
        for arg in args
    )

def is_wrapper(blob: bytes) -> bool:
    # The wrapper's argv carries the wrapped command, which may merely mention
    # frontend_server_aot.dart.snapshot (tentura-uh2m); a sweep running inside
    # or beside the wrapper must never mistake it for an orphan compiler.
    return any(
        arg.rsplit(b"/", 1)[-1] in (
            b"run_with_test_cleanup.sh", b"run_with_test_output_watchdog.py"
        )
        for arg in blob.split(b"\0")
    )

def is_shell_launcher(blob: bytes) -> bool:
    # `bash -c "<wrapper> ... flutter_tester ..."` carries the tester's path in
    # its command text only; killing it would take the launching shell (and its
    # exit status) down with the sweep (tentura-ux9e).
    argv0 = blob.split(b"\0", 1)[0].rsplit(b"/", 1)[-1]
    return argv0 in (b"bash", b"sh", b"dash", b"zsh")

victims = []
lane_tmp = os.fsencode("TMPDIR=" + os.environ["TMPDIR"]) if os.environ.get("TENTURA_TEST_LANE") else None
for p in pathlib.Path("/proc").iterdir():
    if not p.name.isdigit():
        continue
    pid = p.name
    if lane_tmp is not None:
        try:
            entries = (p / "environ").read_bytes().split(b"\0")
        except OSError:
            continue
        if lane_tmp not in entries or not any(e.startswith(b"TENTURA_TEST_CLEANUP_RUN=") for e in entries):
            continue
    blob = cmd(pid)
    if is_wrapper(blob) or is_shell_launcher(blob):
        continue
    if b"flutter_tester" in blob and not owned_by_test_runner(pid):
        victims.append(int(pid))
        continue
    if (
        b"frontend_server" in blob
        and not is_web_compiler(blob)
        and not owned_by_test_runner(pid)
    ):
        victims.append(int(pid))

for pid in victims:
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass
if victims:
    time.sleep(1)
for pid in victims:
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
if victims:
    print(" ".join(str(p) for p in victims))
PY
}

sweep_tmpfs() {
  python3 - <<'PY'
import fcntl, os, pathlib, shutil, stat, time

def live_cmdlines() -> bytes:
    blobs = []
    for p in pathlib.Path("/proc").iterdir():
        if not p.name.isdigit():
            continue
        try:
            blobs.append((p / "cmdline").read_bytes())
        except (FileNotFoundError, PermissionError):
            pass
    return b"\n".join(blobs)

def tree_is_stale(root: pathlib.Path, cutoff: float) -> bool:
    pending = [root]
    while pending:
        path = pending.pop()
        info = path.lstat()
        if info.st_mtime >= cutoff:
            return False
        if stat.S_ISDIR(info.st_mode):
            pending.extend(path.iterdir())
    return True

def idle_roots(roots):
    for root in roots:
        try:
            fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY)
        except OSError:
            continue
        try:
            # A wrapped run can be alive outside this sweeper's PID namespace.
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            continue
        else:
            yield root
        finally:
            os.close(fd)

live = live_cmdlines()
web_cutoff = time.time() - 12 * 60 * 60
# TENTURA_TEST_CLEANUP_SYSTEM_TMP stands in for /tmp in sandboxed tests: their
# restricted /proc view hides the real test runner, whose kernels sit in /tmp
# on CI (no TMPDIR there), so sweeping the real /tmp would delete them.
system_tmp = os.environ.get("TENTURA_TEST_CLEANUP_SYSTEM_TMP") or "/tmp"
roots = {pathlib.Path(os.environ.get("TMPDIR") or "/tmp")}
if not os.environ.get("TENTURA_TEST_LANE"):
    roots.add(pathlib.Path(system_tmp))
removed = []
for root in idle_roots(roots):
  for pat in ("flutter_tools.*", "dart_test.kernel.*"):
    for d in root.glob(pat):
        if not d.exists():
            continue
        token = d.name.encode()
        if token in live:
            continue
        directory_fd = None
        try:
            # Keep the activity grace period for legacy Flutter workspaces.
            if pat == "flutter_tools.*" and (
                any(d.glob("flutter_tool.*")) or any(d.glob("flutter_test.*"))
            ) and not tree_is_stale(d, web_cutoff):
                continue
            if d.is_dir():
                if pat == "flutter_tools.*":
                    # Web launchers lock their workspace before publishing it.
                    # Keep our lock through deletion to arbitrate concurrent sweeps.
                    directory_fd = os.open(d, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
                    fcntl.flock(directory_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                shutil.rmtree(d, ignore_errors=True)
            else:
                d.unlink(missing_ok=True)
            removed.append(str(d))
        except OSError:
            pass
        finally:
            if directory_fd is not None:
                os.close(directory_fd)
if removed:
    print("\n".join(removed))
PY
}

# Drops private TMPDIRs that nested-wrapper harnesses leaked.
#
# Acceptance harnesses run a nested wrapped `dart test` with a private
# `tentura-*` TMPDIR and delete it in `finally`, which never runs when the
# outer test is SIGKILLed. Each leftover holds a multi-GB
# dart_test.kernel.*; 80 GB of them piled up in packages/server/.dart_tool
# by 2026-10-02. A dir is reclaimed only when it looks like a nested-wrapper
# TMPDIR (it holds tentura-test-cleanup/ or dart_test.*), no live process
# has TMPDIR or cwd inside it, and it is older than NESTED_TMP_MIN_AGE_MIN
# minutes (covers the gap between mkdtemp and the nested spawn). Safe while
# other wrapped runs are active, so sweep_run calls it before that check.
sweep_nested_tmpdirs() {
  python3 - "${TMPDIR:-/tmp}" "$(dirname "$SELF")/.." "${NESTED_TMP_MIN_AGE_MIN:-10}" <<'PY'
import fcntl, os, pathlib, shutil, sys, time

tmp = pathlib.Path(sys.argv[1])
repo = pathlib.Path(sys.argv[2]).resolve()
min_age = float(sys.argv[3]) * 60

in_use = []
for p in pathlib.Path("/proc").iterdir():
    if not p.name.isdigit():
        continue
    try:
        in_use.append(os.readlink(p / "cwd"))
    except OSError:
        pass
    try:
        env = (p / "environ").read_bytes()
    except OSError:
        continue
    for entry in env.split(b"\0"):
        if entry.startswith(b"TMPDIR="):
            in_use.append(os.fsdecode(entry[len(b"TMPDIR="):]))


def busy(d: str) -> bool:
    return any(u == d or u.startswith(d + "/") for u in in_use)


def nested_signature(d: pathlib.Path) -> bool:
    if (d / "tentura-test-cleanup").is_dir():
        return True
    return any(d.glob("dart_test.*"))


workspaces = tmp.parent if tmp.parent.name == ".dart-test-runs" else tmp / ".dart-test-runs"
roots = [tmp, workspaces]
if not os.environ.get("TENTURA_TEST_LANE"):
    roots += sorted(repo.glob("packages/*/.dart_tool"))
now = time.time()
removed = []
for root in roots:
    for d in root.glob("tentura-*"):
        try:
            if d == tmp or d.is_symlink() or not d.is_dir() or d.name == "tentura-test-cleanup":
                continue
            if now - d.stat().st_mtime < min_age:
                continue
        except OSError:
            continue
        if not nested_signature(d) or busy(str(d.resolve())):
            continue
        try:
            fd = os.open(d, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        except OSError:
            continue
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            shutil.rmtree(d, ignore_errors=True)
            removed.append(str(d))
        except OSError:
            pass
        finally:
            os.close(fd)
if removed:
    print("\n".join(removed))
PY
}

# Drops disposable Postgres databases left behind by killed test runs.
#
# Each pg test creates `tentura_test_*` and drops it in teardown; a SIGKILLed
# run leaves it. They accumulate — 113 were found on 2026-09-20 — and every
# `CREATE DATABASE` the suite issues gets slower, because the catalog and the
# template copy both grow. One run with that backlog took 4:35 against a usual
# 3:30 and failed five unrelated tests on 30-second timeouts.
#
# Runs only under `--sweep-only` outside the cleanup self-tests. Only databases
# with no active connection and older than PG_GC_MIN_AGE_MIN minutes are
# dropped, so a concurrent run's databases are never touched either.
# `tentura_test_tpl_*` are schema templates, deliberately long-lived and
# reused across runs; they are dropped only when superseded, which needs
# `datistemplate` cleared first.
PG_GC_MIN_AGE_MIN="${PG_GC_MIN_AGE_MIN:-120}"

sweep_pg_databases() {
  command -v docker >/dev/null 2>&1 || return 0
  local container
  for container in postgres postgres-test; do
    docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$container" || continue
    PG_GC_CONTAINER="$container" sweep_pg_databases_in || true
  done
  return 0
}

sweep_pg_databases_in() {

  local keep_tpl
  keep_tpl="$(pg_gc_psql "SELECT datname FROM pg_database
                          WHERE datname LIKE 'tentura_test_tpl_%'" || true)"

  local victims
  victims="$(pg_gc_psql "
    SELECT d.datname
      FROM pg_database d
     WHERE d.datname LIKE 'tentura_test_%'
       AND d.datname NOT LIKE 'tentura_test_tpl_%'
       AND NOT EXISTS (
             SELECT 1 FROM pg_stat_activity a WHERE a.datname = d.datname)
       AND COALESCE(
             (pg_stat_file('base/' || d.oid::text, true)).modification,
             now() - interval '1 day')
           < now() - interval '${PG_GC_MIN_AGE_MIN} minutes'
  " || true)"

  local dropped=0 db
  while IFS= read -r db; do
    [[ -z "$db" ]] && continue
    pg_gc_psql "DROP DATABASE IF EXISTS \"$db\" WITH (FORCE)" >/dev/null 2>&1 \
      && dropped=$((dropped + 1))
  done <<<"$victims"

  [[ "$dropped" -gt 0 ]] && log "$PG_GC_CONTAINER: dropped $dropped stale tentura_test_* database(s)"
  [[ -n "${keep_tpl:-}" ]] && log "$PG_GC_CONTAINER: kept schema template(s): $(echo "$keep_tpl" | tr '\n' ' ')"
  return 0
}

pg_gc_psql() {
  docker exec "${PG_GC_CONTAINER:-postgres}" psql -U postgres -d postgres -tAc "$1" 2>/dev/null
}


# Marker dirs of other wrapped runs still in flight (excludes our own).
# The heuristic orphan/tmpfs sweeps below cannot tell "leftover from a dead
# run" apart from "resource of a live concurrent run", so when another
# wrapped invocation is still active we skip them entirely — same policy as
# sweep_pg_databases never touching a concurrent run's databases.
# Also treat any live process carrying TENTURA_TEST_CLEANUP_RUN=<other> as
# active, so a peer cannot race ahead of the victim's mkdir of its marker dir.
other_active_markers() {
  local self_marker="$1" d name reaper_pid wrapper_pid our_tmp="${TMPDIR:-/tmp}"
  # A missing STATE_ROOT must NOT short-circuit the /proc scan below: nested
  # acceptance harnesses hand a wrapped run a private TMPDIR and delete it in
  # `finally` right as the wrapper exits, so by the time the reaper sweeps,
  # STATE_ROOT can be gone while other runs are still active (tentura-u6e).
  if [[ -d "$STATE_ROOT" ]]; then
    for d in "$STATE_ROOT"/*/; do
      [[ -d "$d" ]] || continue
      name="$(basename "$d")"
      [[ "$name" == "$self_marker" ]] && continue
      # Ignore stale pre-* sweep labels if any ever leaked as dirs.
      [[ "$name" == pre-* ]] && continue
      # A marker dir alone does not mean its run is still active: the reaper
      # only rm -rf's it on a clean exit, so a SIGKILLed wrapper+reaper leaks
      # the dir forever, which used to permanently disable every future sweep
      # (tentura-2tj). Trust it only while its own recorded reaper.pid is a
      # live process; otherwise it's a stale leftover -- reclaim it now so the
      # next run doesn't have to rediscover it.
      # Between the wrapper creating its marker dir and its reaper publishing
      # reaper.pid, the dir is owned by the wrapper: it is published already
      # carrying wrapper.pid (see create_marker), so a dir whose wrapper is
      # alive is not stale yet (tentura-1hx).
      reaper_pid="$(cat "$d/reaper.pid" 2>/dev/null || true)"
      wrapper_pid="$(cat "$d/wrapper.pid" 2>/dev/null || true)"
      if [[ -n "$reaper_pid" ]] && kill -0 "$reaper_pid" 2>/dev/null; then
        printf '%s\n' "$name"
      elif [[ -n "$wrapper_pid" ]] && kill -0 "$wrapper_pid" 2>/dev/null; then
        printf '%s\n' "$name"
      else
        rm -rf "$d" 2>/dev/null || true
      fi
    done
  fi
  # Scoped runs publish the marker before launching the command and keep the
  # lane lock through reaping. A tag without a live marker can be an orphan.
  [[ -z "${TENTURA_TEST_LANE:-}" ]] || return 0
  python3 - "$self_marker" "$our_tmp" <<'PY'
import pathlib, sys

self_marker = sys.argv[1].encode()
our_tmp = sys.argv[2].encode()
prefix_run = b"TENTURA_TEST_CLEANUP_RUN="
prefix_tmp = b"TMPDIR="


def peer_tmpdir(env: bytes) -> bytes:
    for entry in env.split(b"\0"):
        if entry.startswith(prefix_tmp):
            value = entry[len(prefix_tmp) :]
            return value if value else b"/tmp"
    return b"/tmp"


for p in pathlib.Path("/proc").iterdir():
    if not p.name.isdigit():
        continue
    try:
        env = (p / "environ").read_bytes()
    except (FileNotFoundError, PermissionError, ProcessLookupError):
        continue
    if peer_tmpdir(env) != our_tmp:
        continue
    for entry in env.split(b"\0"):
        if not entry.startswith(prefix_run):
            continue
        value = entry[len(prefix_run) :]
        if value and value != self_marker and not value.startswith(b"pre-"):
            print(value.decode("ascii", "replace"))
PY
}

# flutter test leaves incremental kernels (*.cache.dill.track.dill, pack.dill)
# and test_cache under packages/client/build: 45-195 MB each, 66 GB piled up on
# the SSD once. The dir is meant to be a tmpfs (AGENTS.md Verify). Alloy beads
# share this one dir (no per-bead worktree), and the kernels are the cache the
# next bead reuses, so files go only when idle for TENTURA_BUILD_CACHE_MAX_AGE_MIN
# (default 120) or, under size pressure (>70% full), oldest first until <50%.
# Files touched in the last 5 minutes are never removed. Only these test
# caches are ever removed, never other build output (benchmark results,
# native_assets, ...). Only reached when no wrapped run is active.
sweep_client_build_cache() {
  local build max_age used_pct entry
  # The build path is never resolved: a symlink anywhere on the way would
  # make its target the trusted root, so a symlinked build is not swept.
  build="$REPO_ROOT/packages/client/build"
  if [[ -L "$build" ]]; then
    log "not sweeping $build: it is a symlink"
    return 0
  fi
  [[ -d "$build" ]] || return 0
  max_age="${TENTURA_BUILD_CACHE_MAX_AGE_MIN:-120}"
  while IFS= read -r -d '' entry; do
    remove_build_cache_file "$build" "${entry#* }"
  done < <(build_cache_files "$build" "$max_age")
  used_pct="$(df --output=pcent "$build" 2>/dev/null | tail -1 | tr -dc '0-9')"
  [[ "$(findmnt -no FSTYPE -T "$build" 2>/dev/null)" == tmpfs ]] || return 0
  if [[ -n "${used_pct:-}" ]] && (( used_pct > 70 )); then
    log "client build tmpfs ${used_pct}% full: removing oldest cache files"
    while IFS= read -r -d '' entry; do
      remove_build_cache_file "$build" "${entry#* }"
      used_pct="$(df --output=pcent "$build" | tail -1 | tr -dc '0-9')"
      if [[ -n "$used_pct" ]] && (( used_pct < 50 )); then break; fi
    done < <(build_cache_files "$build" 5 | sort -z -n)
  fi
  return 0
}

# NUL-terminated "<mtime> <path>" of the flutter test caches under build $1
# idle for more than $2 minutes: incremental kernels and test_cache files.
# find -P never follows a symlink, and -type f skips symlinked files.
build_cache_files() {
  local build="$1" minutes="$2"
  find -P "$build" -maxdepth 3 -type f \( -name '*.cache.dill.track.dill' -o -name 'pack.dill' \) \
    -mmin +"$minutes" -printf '%T@ %p\0' 2>/dev/null || true
  if [[ -d "$build/test_cache" && ! -L "$build/test_cache" ]]; then
    find -P "$build/test_cache" -type f -mmin +"$minutes" -printf '%T@ %p\0' 2>/dev/null || true
  fi
}

# Removes one cache file by its exact (NUL-delimited, never re-read) path,
# only if it is a regular file below $build with no symlink or `..` between.
remove_build_cache_file() {
  local build="$1" path="$2" dir
  [[ -n "$build" && "$build" != / && "$path" == "$build"/?* ]] || return 0
  dir="$path"
  while [[ "$dir" != "$build" ]]; do
    if [[ -L "$dir" || "${dir##*/}" == .. || "${dir##*/}" == . ]]; then
      log "not removing $path: not a test cache file inside $build"
      return 0
    fi
    dir="${dir%/*}"
  done
  [[ -f "$path" ]] || return 0
  rm -f -- "$path"
}

sweep_run() {
  local run_id="$1"
  kill_tagged_tree "$run_id"
  # The wrapper and reaper inherit the same workspace lease. Release it only
  # after the command and its tagged descendants have been stopped.
  flock -u 7 2>/dev/null || true
  exec 7<&-
  if [[ "${TMPDIR:-}" == */.dart-test-runs/tentura-dart-test."$run_id" ]]; then
    rm -rf -- "$TMPDIR"
    return
  fi
  sleep 0.4
  local leaked
  leaked="$(sweep_nested_tmpdirs || true)"
  if [[ -n "${leaked:-}" ]]; then
    log "removed leaked nested TMPDIRs:"
    printf '%s\n' "$leaked" | sed 's/^/  /' >&2
  fi
  if [[ -n "$(other_active_markers "${run_id#pre-}")" ]]; then
    log "skipping orphan/tmpfs sweep: another wrapped run is active"
    return 0
  fi
  local orphans
  orphans="$(kill_orphan_testers || true)"
  [[ -n "${orphans:-}" ]] && log "killed orphan test leftovers: $orphans"
  if [[ "${TENTURA_TEST_LANE:-}" != shared-instance ]]; then
    sweep_client_build_cache
  fi
  local gone
  gone="$(sweep_tmpfs || true)"
  if [[ -n "${gone:-}" ]]; then
    log "removed unreferenced tmpfs:"
    printf '%s\n' "$gone" | sed 's/^/  /' >&2
  fi
}

# Publish the marker dir atomically with wrapper.pid inside, so no sweep ever
# sees it empty and mistakes it for a stale leftover (tentura-1hx). The staging
# name is dot-prefixed, which the "$STATE_ROOT"/*/ scan skips.
create_marker() {
  local marker="$1" staging
  staging="$STATE_ROOT/.new-${marker##*/}"
  { mkdir -p "$staging" && echo "$$" >"$staging/wrapper.pid" && mv "$staging" "$marker"; } 2>/dev/null ||
    { rm -rf "$staging"; mkdir -p "$marker"; } 2>/dev/null || true
}

wait_reaper_ready() {
  local marker="$1" n=0
  while (( n < 40 )); do
    [[ -s "$marker/reaper.pid" ]] && kill -0 "$(cat "$marker/reaper.pid")" 2>/dev/null && return 0
    sleep 0.05
    n=$((n + 1))
  done
  log "warning: reaper did not publish pid"
  return 1
}

run_reaper() {
  local run_id="" parent="" launcher="" deadline=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id) run_id="$2"; shift 2 ;;
      --parent) parent="$2"; shift 2 ;;
      --launcher) launcher="$2"; shift 2 ;;
      --deadline) deadline="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  # The marker is $STATE_ROOT/<run id> and is removed recursively at the
  # end: an empty or path-like id would make it the state directory itself
  # or a path outside it. Run ids are uuid4 hex (main).
  if [[ ! "$run_id" =~ ^[0-9a-f]{32}$ ]]; then
    log "reaper: refusing malformed run id '$run_id'"
    exit 0
  fi
  local marker="$STATE_ROOT/$run_id"
  # Bookkeeping is best-effort (tentura-ah4): with no marker dir the run has
  # no reaper, but the wrapped command must not care.
  mkdir -p "$marker" 2>/dev/null || exit 0
  { echo "$$" >"$marker/reaper.pid"; } 2>/dev/null || exit 0
  trap '' HUP
  local now
  while true; do
    now="$(date +%s)"
    if [[ -n "$deadline" && "$now" -ge "$deadline" ]]; then
      log "reaper: deadline reached for $run_id"
      break
    fi
    if [[ -n "$parent" ]] && ! kill -0 "$parent" 2>/dev/null; then
      log "reaper: wrapper $parent is gone"
      break
    fi
    if [[ -f "$marker/done" ]]; then
      break
    fi
    # The launcher (whoever spawned the wrapper) died while the wrapper lives:
    # agent sandboxes SIGKILL their own process, not the wrapper, which would
    # otherwise keep its command and tmpfs cache alive until --timeout. A
    # wrapper started detached has init/a subreaper as launcher, which never
    # dies. /proc, not kill -0: signalling another user's pid 1 is EPERM.
    if [[ -n "$launcher" && ! -d "/proc/$launcher" ]]; then
      log "reaper: launcher $launcher of $run_id is gone, tearing the run down"
      break
    fi
    sleep 1
  done
  sweep_run "$run_id"
  rm -rf "$marker"
}

# Holds the test locks on fds 8/9 in the wrapper and detached reaper,
# so a SIGKILLed wrapper's suite keeps the queue blocked until the reaper ends it.
# Wrapped commands must not inherit it: long-lived analyzer daemons can retain
# the descriptor after a completed lint run and block the queue indefinitely.
acquire_test_locks() {
  local wait_secs="$1"; shift
  local -a lanes=("$@") locks=() fds=(9 8)
  local i lock busy noted="" waited=0 next_note=0
  for i in "${!lanes[@]}"; do
    lock="${TENTURA_TEST_LOCK:-${XDG_CACHE_HOME:-$HOME/.cache}/tentura-tests-${lanes[i]}.lock}"
    mkdir -p "$(dirname "$lock")" || return 1
    if (( i )); then
      exec 8>>"$lock" || return 1
    else
      exec 9>>"$lock" || return 1
    fi
    locks+=("$lock")
  done
  # All or nothing: never hold one lock while waiting for another, or a run
  # that needs only the held one stands still behind this one.
  while true; do
    busy=""
    for i in "${!lanes[@]}"; do
      flock -n "${fds[i]}" || { busy="$i"; break; }
    done
    [[ -n "$busy" ]] || break
    for (( i = 0; i < busy; i++ )); do flock -u "${fds[i]}"; done
    if [[ "$busy" != "$noted" ]] || (( waited >= next_note )); then
      log "queued behind another test run on ${lanes[busy]} lock ($(cat "${locks[busy]}.holder" 2>/dev/null || echo unknown)); waited ${waited}s"
      noted="$busy" next_note=$(( waited + 60 ))
    fi
    if (( waited >= wait_secs )); then
      log "gave up waiting for the test lock after ${wait_secs}s"
      return 1
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done
  for lock in "${locks[@]}"; do
    printf 'pid %s since %s: %s\n' "$$" "$(date +%H:%M:%S)" "${CMD_SUMMARY:-?}" >"$lock.holder" 2>/dev/null || true
  done
}

acquire_run_locks() {
  local wait_secs="$1" lane="${TENTURA_TEST_LANE:-}"
  local held="${TENTURA_TEST_LOCK_HELD:-}"
  [[ "${TENTURA_TEST_LOCK:-}" != off ]] || return 0
  if [[ -n "$held" ]]; then
    [[ "$held" == "${lane:-both}" || "$held" == both || "$held" == 1 ]] && return 0
    log "nested run cannot switch from the $held lock to ${lane:-both locks}"
    return 1
  fi
  if [[ -n "$lane" || -n "${TENTURA_TEST_LOCK:-}" ]]; then
    acquire_test_locks "$wait_secs" "${lane:-shared-instance}" || return
  else
    acquire_test_locks "$wait_secs" shared-instance cpu || return
  fi
  export TENTURA_TEST_LOCK_HELD="${lane:-both}"
}

select_test_lane() {
  [[ -z "${TENTURA_TEST_LANE:-}" && "$#" -ge 2 && "${1##*/}" == dart && "$2" == test ]] || return 0
  shift 2
  while (( $# )); do
    local tags=""
    case "$1" in
      -t|--tags) if (( $# > 1 )); then tags="$2"; shift; fi ;;
      --tags=*) tags="${1#*=}" ;;
    esac
    if [[ "$tags" =~ (^|[^a-zA-Z0-9_-])(pg|mr|multi-connection|perf|load|rss-isolated)([^a-zA-Z0-9_-]|$) ]]; then
      export TENTURA_TEST_LANE=shared-instance
      return
    fi
    shift
  done
}

parse_duration_seconds() {
  # GNU timeout suffixes: s/m/h/d. Integer or float seconds with no suffix.
  python3 - "$1" <<'PY'
import sys
raw = sys.argv[1].strip().lower()
mult = {"s": 1, "m": 60, "h": 3600, "d": 86400}
if raw[-1:] in mult and raw[:-1].replace(".", "", 1).isdigit():
    print(int(float(raw[:-1]) * mult[raw[-1]]))
elif raw.replace(".", "", 1).isdigit():
    print(int(float(raw)))
else:
    sys.exit(1)
PY
}

# Flutter rejects missing paths before analyzing any file. A move split across
# the index and worktree can appear as a deletion in one diff and an addition
# in the other. Keep both lists, but pass only live paths to changed-file
# analysis, before the caller strips the package prefix. Explicit paths and
# the caller's empty-selection check are left alone.
select_live_analyzer_paths() {
  local -n command_args="$1"
  local changes='(git diff --name-only; git diff --name-only --cached)'
  [[ "${command_args[0]##*/}" == bash && "${command_args[1]:-}" == -c &&
     "${command_args[2]:-}" == 'files=$( '"$changes"' | '* &&
     "${command_args[2]}" == *'flutter analyze $files' ]] || return 0

  local live='while IFS= read -r path; do if [[ -f "$path" ]]; then echo "$path"; fi; done'
  command_args[2]="${command_args[2]/"$changes"/"$changes | $live"}"
}

# Dart loads unrelated suites to discover tags when it is given no test paths
# or a directory, and keeps every compiled kernel until it exits. Give the
# serial server check the same candidates as CI, keeping Dart's filters: the
# files under test/ (or under each directory named after the flags) that
# mention the tag.
select_multi_connection_pg_tests() {
  local -n command_args="$1"
  local files directory script_dir="${SELF%/*}"
  [[ "$PWD" -ef "$script_dir/../packages/server" &&
     "${#command_args[@]}" -ge 8 &&
     "${command_args[0]##*/}" == dart &&
     "${command_args[1]}" == test ]] || return 0
  local i tags="" exclude_tags="" concurrency=""
  for (( i = 2; i < 8; i += 2 )); do
    case "${command_args[i]}" in
      --tags) tags="${command_args[i+1]}" ;;
      --exclude-tags) exclude_tags="${command_args[i+1]}" ;;
      -j) concurrency="${command_args[i+1]}" ;;
      *) return 0 ;;
    esac
  done
  [[ "$tags" == multi-connection && "$exclude_tags" == mr && "$concurrency" == 1 ]] || return 0
  local -a directories=("${command_args[@]:8}")
  (( ${#directories[@]} )) || directories=(test)
  for directory in "${directories[@]}"; do
    [[ -d "$directory" ]] || return 0
  done

  local -a selected=()
  for directory in "${directories[@]}"; do
    files="$(python3 "$script_dir/ci_select_tests.py" "$directory" --tag multi-connection)" || return
    [[ -z "$files" ]] || mapfile -t -O "${#selected[@]}" selected <<< "$files"
  done
  if (( ! ${#selected[@]} )); then
    log "No server test files mention the multi-connection tag."
    return 79
  fi
  command_args=("${command_args[@]:0:8}" "${selected[@]}")
}

# Timing-sensitive tests (tag `timing`) run only in scripts/run_tests.sh
# timing-sweep, which marks its runs with TENTURA_TEST_TIMING_SWEEP=1. Every
# other test-runner command (`dart test`, `/sdk/bin/dart run test`,
# `flutter --no-version-check test`, `env PATH=... dart test`, ...) gets
# `timing` merged into its one --exclude-tags selector (Flutter keeps only the
# last one); selecting the tag is refused. scripts/test_tags.py decides what
# is a runner and does the rewrite.
exclude_timing_tests() {
  local -n command_args="$1"
  [[ "${TENTURA_TEST_TIMING_SWEEP:-0}" != 1 ]] || return 0
  case "${command_args[0]##*/}" in dart|flutter|env) ;; *) return 0 ;; esac
  local rewritten rc=0
  rewritten="$(python3 "${SELF%/*}/test_tags.py" exclude timing -- "${command_args[@]}" | base64 -w0; exit "${PIPESTATUS[0]}")" || rc=$?
  if (( rc == 3 )); then
    log "timing-tagged tests run only in scripts/run_tests.sh timing-sweep"
    return 2
  fi
  (( rc == 0 )) || return "$rc"
  mapfile -d '' -t command_args < <(printf '%s' "$rewritten" | base64 -d)
}

# The pool-size-one check may pass the entire PG inventory to one dart test.
# CI's step 1 (`env TENTURA_TEST_PG_POOL_SIZE=1 dart test --tags pg ...`)
# names no paths, so Dart would compile every suite under test/ in one run;
# give it the same candidates as CI (files that mention the tag), as for the
# multi-connection check. Only split the options whose behavior is preserved
# across independent runs.
batch_pool_one_pg_tests() {
  local -n command_args="$1"
  local runner=0 pg=0 file files
  local pool="${TENTURA_TEST_PG_POOL_SIZE:-}"
  local chunk_size="${TENTURA_TEST_CHUNK:-80}"
  if [[ "${command_args[0]##*/}" == env ]]; then
    runner=1
    while [[ "${command_args[runner]:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
      if [[ "${command_args[runner]}" == TENTURA_TEST_PG_POOL_SIZE=* ]]; then
        pool="${command_args[runner]#*=}"
      fi
      runner=$((runner + 1))
    done
  fi
  local first_file=$((runner + 2))
  [[ "$pool" == 1 &&
     "${command_args[runner]##*/}" == dart &&
     "${command_args[runner+1]:-}" == test &&
     "$chunk_size" =~ ^[1-9][0-9]*$ ]] || return 0
  while (( first_file < ${#command_args[@]} )); do
    case "${command_args[first_file]}" in
      --tags) [[ "${command_args[first_file+1]:-}" == pg ]] || return 0; pg=1 ;;
      --reporter) [[ "${command_args[first_file+1]:-}" == expanded ]] || return 0 ;;
      -j|--concurrency|--exclude-tags) ;;
      *) break ;;
    esac
    first_file=$((first_file + 2))
  done
  (( pg )) || return 0
  if (( first_file == ${#command_args[@]} )); then
    [[ "$PWD" -ef "${SELF%/*}/../packages/server" ]] || return 0
    files="$(python3 "${SELF%/*}/ci_select_tests.py" test --tag pg)" || return
    if [[ -z "$files" ]]; then
      log "No server test files mention the pg tag."
      return 79
    fi
    mapfile -t -O "$first_file" command_args <<< "$files"
  fi
  (( ${#command_args[@]} - first_file > chunk_size )) || return 0
  for file in "${command_args[@]:first_file}"; do
    [[ "$file" == *_test.dart && "$file" != -* && -f "$file" ]] || return 0
  done
  command_args=("$SELF" --run-pg-batches "$chunk_size" "$first_file" "${command_args[@]}")
}

# Each compiler exits before the next batch starts, releasing its kernels.
# The outer wrapper owns the shared lock, timeout, watchdog and cleanup.
run_pg_batches() {
  local chunk_size="$1" first_file="$2"
  shift 2
  local -a command_args=("$@")
  local total=$(( $# - first_file )) offset=0 rc=0 batch_rc ran=0
  local no_tests=79 # dart test's status when filters select no tests.
  while (( offset < total )); do
    log "PostgreSQL batch $((offset / chunk_size + 1))/$(((total + chunk_size - 1) / chunk_size))"
    batch_rc=0
    "${command_args[@]:0:first_file}" "${command_args[@]:first_file+offset:chunk_size}" || batch_rc=$?
    if (( batch_rc != no_tests )); then
      ran=1
      if (( rc == 0 )); then rc=$batch_rc; fi
    fi
    offset=$((offset + chunk_size))
  done
  if (( ! ran )); then return "$no_tests"; fi
  return "$rc"
}

main() {
  local timeout="$DEFAULT_TIMEOUT" sweep_only=0 use_lock=1 lock_wait="3h"
  local inactivity="${TEST_INACTIVITY_TIMEOUT:-10m}"
  local private_dart_workspace=0
  local -a cmd=()
  # Marker, staging and workspace removal targets all derive from TMPDIR:
  # make it absolute once, before any of them is built.
  if [[ -n "${TMPDIR:-}" && "$TMPDIR" != /* ]]; then
    export TMPDIR="$PWD/$TMPDIR"
  fi
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --reaper) shift; STATE_ROOT="${TMPDIR:-/tmp}/tentura-test-cleanup"; run_reaper "$@"; exit 0 ;;
      --run-pg-batches) shift; run_pg_batches "$@"; exit 0 ;;
      --sweep-only) sweep_only=1; shift ;;
      --timeout)
        timeout="$2"
        shift 2
        ;;
      --inactivity) inactivity="$2"; shift 2 ;;
      --no-lock) use_lock=0; shift ;;
      --lock-wait) lock_wait="$2"; shift 2 ;;
      -h|--help) usage ;;
      --) shift; cmd=("$@"); break ;;
      *) cmd=("$@"); break ;;
    esac
  done

  # fd 7 is reserved for the workspace lease passed to the reaper.
  exec 7<&-
  if (( ! sweep_only )) && (( ${#cmd[@]} == 0 )); then usage; fi
  if [[ "${cmd[0]:-}" && "${cmd[0]##*/}" == dart && "${cmd[1]:-}" == test ]]; then
    private_dart_workspace=1
  fi
  # A nested wrapper with no requested lane reuses its caller's lock.
  if [[ -z "${TENTURA_TEST_LANE:-}" ]]; then
    case "${TENTURA_TEST_LOCK_HELD:-}" in
      cpu|shared-instance) export TENTURA_TEST_LANE="$TENTURA_TEST_LOCK_HELD" ;;
    esac
  fi
  select_test_lane "${cmd[@]}"
  configure_workspace
  select_postgres_target

  if [[ "$use_lock" -eq 1 ]]; then
    local wait_secs
    wait_secs="$(parse_duration_seconds "$lock_wait")" || { log "invalid --lock-wait '$lock_wait'"; exit 2; }
    CMD_SUMMARY="$(pwd | sed "s|$HOME|~|"): ${cmd[*]:0:6}" acquire_run_locks "$wait_secs" || exit 75
  fi

  # Best-effort (tentura-ah4): a full or unwritable TMPDIR (e.g. tmpfs out of
  # inodes) must not stop the wrapped command from running.
  mkdir -p "$STATE_ROOT" 2>/dev/null || true

  maybe_cd_packages_client_for_flutter_test cmd

  if [[ "$sweep_only" -eq 1 ]]; then
    sweep_run "sweep-only-$$"
    # Cleanup self-tests use this mode for their process and file fixtures.
    # Reserve database maintenance for standalone sweeps.
    if [[ -z "${SELFTEST_ISOLATED:-}" && "${TENTURA_TEST_LANE:-}" != cpu ]]; then
      sweep_pg_databases || true
    fi
    exit 0
  fi

  local secs
  secs="$(parse_duration_seconds "$timeout")" || {
    log "invalid --timeout '$timeout'"
    exit 2
  }

  local inactivity_secs
  inactivity_secs="$(parse_duration_seconds "$inactivity")" || {
    log "invalid --inactivity '$inactivity'"
    exit 2
  }
  local -a command_launcher=(setsid -f -w)
  if (( inactivity_secs > 0 )); then
    command_launcher=(python3 "$(dirname "$SELF")/run_with_test_output_watchdog.py"
      "$inactivity_secs" "$inactivity" "$(parse_duration_seconds "$KILL_AFTER")")
  fi

  select_live_analyzer_paths cmd
  select_multi_connection_pg_tests cmd
  exclude_timing_tests cmd || exit
  # Nested runners too: `env X=1 dart test`, `bash -c 'flutter test ...'` and
  # scripts that call them resolve dart/flutter through these shims.
  if [[ -d "${SELF%/*}/test_runner_shims" ]]; then
    export PATH="${SELF%/*}/test_runner_shims:$PATH"
  else
    log "missing ${SELF%/*}/test_runner_shims: nested dart/flutter test runs keep timing tests"
  fi
  batch_pool_one_pg_tests cmd

  local run_id
  run_id="$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
  if (( private_dart_workspace )); then
    local workspaces="$TMPDIR/.dart-test-runs"
    TMPDIR="$workspaces/tentura-dart-test.$run_id"
    if ! mkdir -p "$workspaces" || ! mkdir "$TMPDIR"; then
      log "could not create the private Dart test workspace"
      exit 75
    fi
    STATE_ROOT="$TMPDIR/tentura-test-cleanup"
  fi
  local marker="$STATE_ROOT/$run_id"
  create_marker "$marker"
  local deadline=$(( $(date +%s) + secs + 45 ))
  local launcher="$PPID"

  # Pre-sweep leftovers from previous killed agents before we start more.
  sweep_run "pre-$run_id"

  # Hold an inode lock visible even to cleanup processes with a different
  # /proc view. A missing or unreadable TMPDIR still gets best-effort cleanup.
  if { exec 7<"${TMPDIR:-/tmp}"; } 2>/dev/null; then
    flock -s 7 || exec 7<&-
  fi

  log "run $run_id timeout=$timeout cwd=$(pwd)"
  # Braces silence the shell's own "cannot open reaper.log" redirect error.
  { setsid -f -- "$SELF" --reaper --run-id "$run_id" --parent "$$" --launcher "$launcher" --deadline "$deadline" \
    </dev/null >>"$marker/reaper.log" 2>&1; } 2>/dev/null || true
  wait_reaper_ready "$marker" || true

  local rc=0
  trap 'rc=143; log "signal, sweeping $run_id"; { : >"$marker/done"; } 2>/dev/null || true; trap - EXIT; sweep_run "$run_id"; exit $rc' INT TERM
  trap '{ : >"$marker/done"; } 2>/dev/null || true; sweep_run "$run_id"' EXIT

  # New session so a SIGKILL of this wrapper's process group cannot
  # silently take the reaper — and so leftover testers are findable by
  # environ even if they later reparent to PID 1.
  # A trap can interrupt the wait builtin. Bash defers it while waiting for
  # a foreground command. Explicitly pass stdin to the asynchronous launcher.
  "${command_launcher[@]}" timeout --kill-after="$KILL_AFTER" -- "$timeout" \
    env -u TENTURA_TEST_LANE TENTURA_TEST_CLEANUP_RUN="$run_id" "${cmd[@]}" <&0 7>&- 8>&- 9>&- &
  wait "$!" || rc=$?

  # tentura-fy2: a concurrent sweep can reclaim this marker dir as stale
  # (e.g. a narrow window around reaper startup elsewhere) even while this
  # run is still legitimately using it. Losing the marker must never lose
  # the real exit code of an already-finished, possibly-passing command.
  { : >"$marker/done"; } 2>/dev/null || true
  trap - EXIT INT TERM
  sweep_run "$run_id"
  exit "$rc"
}

main "$@"
