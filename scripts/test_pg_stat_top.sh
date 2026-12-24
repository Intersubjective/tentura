#!/usr/bin/env bash
# Offline: docker serves one psql response, and diff reads hand-written files.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOP="$ROOT/scripts/pg_stat_top.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work" PATH="$work:$PATH"
dir="$work/pg_stat_top/local"
mkdir -p "$dir"

expect_exit() {
  local status=$1 actual=0
  shift
  "$TOP" "$@" >"$work/out" 2>"$work/err" || actual=$?
  if [[ $status != "$actual" ]]; then
    echo "FAIL: $* exited $actual, expected $status" >&2
    exit 1
  fi
}

cat >"$work/docker" <<'EOF'
#!/usr/bin/env bash
set -eu
cat >"$TMPDIR/sql"
cat "$TMPDIR/response"
EOF
chmod +x "$work/docker"
ln -s docker "$work/ssh"
expect_exit 0 -h
grep -q -- '--limit' "$work/out"
expect_exit 3
expect_exit 3 prod report
expect_exit 3 dev snapshot ../outside
expect_exit 3 local snapshot name --json
expect_exit 3 local report --limit 0
expect_exit 3 local report --limit nope
expect_exit 3 local diff a
expect_exit 3 local report --unknown
[[ ! -e $work/sql ]]
expect_exit 2 local report
grep -q 'local Docker stack' "$work/err"
echo 'OK: help, invalid arguments and unavailable target'

cat >"$dir/a.json" <<'EOF'
{
  "captured":"2026-01-01T10:00:00+00:00", "dbid":5, "stats_reset":null,
  "blks_hit":90, "blks_read":10, "deadlocks":0, "temp_files":0, "size_bytes":1024,
  "statements":[
    {"queryid":"1", "userid":1, "toplevel":true, "stats_since":"2026-01-01T09:00:00+00:00", "calls":20, "total_ms":40, "shared_blks_read":3, "family":"beacon", "query":"SELECT * FROM beacon"},
    {"queryid":"2", "userid":1, "toplevel":true, "stats_since":"2026-01-01T09:00:00+00:00", "calls":1, "total_ms":90, "shared_blks_read":0, "family":"gone", "query":"SELECT * FROM gone"},
    {"queryid":"3", "userid":1, "toplevel":true, "stats_since":"2026-01-01T09:00:00+00:00", "calls":50, "total_ms":10, "shared_blks_read":1, "family":"other", "query":"SELECT * FROM other"}
  ],
  "functions":[{"funcid":4, "name":"public.mr_score", "calls":10, "total_ms":10}]
}
EOF
cat >"$dir/b.json" <<'EOF'
{
  "captured":"2026-01-01T10:01:00+00:00", "dbid":5, "stats_reset":null,
  "blks_hit":95, "blks_read":10, "deadlocks":0, "temp_files":0, "size_bytes":1024,
  "statements":[
    {"queryid":"1", "userid":1, "toplevel":true, "stats_since":"2026-01-01T09:00:00+00:00", "calls":22, "total_ms":48, "shared_blks_read":4, "family":"beacon", "query":"SELECT * FROM beacon"},
    {"queryid":"3", "userid":1, "toplevel":true, "stats_since":"2026-01-01T09:00:00+00:00", "calls":50, "total_ms":10, "shared_blks_read":1, "family":"other", "query":"SELECT * FROM other"},
    {"queryid":"4", "userid":1, "toplevel":true, "stats_since":"2026-01-01T10:00:01+00:00", "calls":3, "total_ms":9, "shared_blks_read":0, "family":"beacon", "query":"UPDATE beacon SET a=$1"}
  ],
  "functions":[{"funcid":4, "name":"public.mr_score", "calls":12, "total_ms":11}]
}
EOF
python3 - "$dir" >"$work/response" <<'PY'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
data = json.loads((root / 'a.json').read_text())
rows = data['statements']
rows[0]['query'] = '/* omit */ SELECT\n  count(*)  ' + ' + $1'*30 + ' FROM "public"."Beacon"'
rows[1]['query'] = "SELECT public.mr_score('omit', $$omit$$) FROM people"
rows[2]['query'] = 'UPDATE "public"."Beacon" SET value = $1'
rows.append(dict(rows[0], userid=2, calls=1, total_ms=10))
print(json.dumps(data))
# A second role's growth would mask the first role's decrease after grouping.
rows[0]['calls'] = 19
rows[-1]['calls'] = 100
(root / 'down.json').write_text(json.dumps(data))
PY
expect_exit 0 local snapshot sample
[[ -s $dir/sample.json ]]
if grep -q omit "$dir/sample.json"; then
  echo 'FAIL: retained a comment or literal in a statement preview' >&2
  exit 1
fi
expect_exit 0 local report --json
python3 - "$work/out" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
assert r['target'] == 'local' and r['hit_pct'] == 90 and r['stats_age_seconds'] == 3600
assert r['by_total_ms'][0]['family'] == 'mr_score'
assert r['by_total_ms'][0]['time_pct'] == 60
assert r['by_calls'][0]['queryid'] == '3'
assert r['by_mean_ms'][0]['queryid'] == '1' and len(r['by_mean_ms']) == 2
first = r['by_shared_blks_read'][0]
assert first['calls'] == 21 and first['family'] == 'beacon'
assert len(first['query']) == 100 and first['query'].startswith('SELECT count(*)') and first['query'].endswith('...')
assert r['families'][1] == dict(name='beacon', calls=71, total_ms=60)
assert r['functions_by_calls'] == r['functions_by_total_ms']
assert r['focus'][0] == dict(name='mr_*', calls=10, total_ms=10)
assert r['focus'][-1]['calls'] is None
PY
expect_exit 0 local report --limit 1 --json
python3 -c 'import json,sys; assert all(len(v)<=1 for v in json.load(sys.stdin).values() if isinstance(v,list))' <"$work/out"
echo 'OK: snapshot, rankings, family grouping, safe previews and JSON limits'

rm "$work/sql"
expect_exit 0 local diff a b --json
python3 - "$work/out" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
new, changed = r['statements']
assert new['queryid'] == '4' and new['status'] == 'new' and new['mean_ratio'] is None
assert r['new_queryids'] == ['4'] and r['disappeared_queryids'] == ['2']
assert changed['calls'] == 2 and changed['total_ms'] == 8 and changed['shared_blks_read'] == 1
assert changed['mean_ms'] == 4 and changed['mean_ratio'] == 2
assert r['functions'][0]['mean_ratio'] == 0.5
assert r['focus'] == [dict(name='mr_*', calls=2, total_ms=1)]
assert r['families'] == [dict(name='beacon', calls=5, total_ms=17)]
PY
expect_exit 0 local diff a b --limit 1
grep -q NEW "$work/out"
grep -q 'disappeared queryids: 1.*2' "$work/out"
expect_exit 3 local diff a down --json
[[ ! -s $work/out ]]
grep -q 'reset.*calls went DOWN' "$work/err"
sed 's/"stats_reset":null/"stats_reset":"changed"/' "$dir/b.json" >"$dir/reset.json"
expect_exit 3 local diff a reset
grep -q 'stats_reset changed' "$work/err"
sed 's/T09:00:00/T09:30:00/g' "$dir/b.json" >"$dir/replaced.json"
expect_exit 3 local diff a replaced
grep -q 'stats_since changed' "$work/err"
sed 's/"total_ms":11/"total_ms":9/' "$dir/b.json" >"$dir/func.json"
expect_exit 3 local diff a func
grep -q 'total_ms went DOWN' "$work/err"
expect_exit 3 local diff b a
[[ ! -e $work/sql ]]
echo 'OK: offline deltas, mean ratios, new/disappeared ids and reset refusal'
