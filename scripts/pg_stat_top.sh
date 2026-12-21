#!/usr/bin/env bash
set -euo pipefail

exec python3 - "$@" <<'PY'
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import defaultdict
from datetime import datetime, timedelta
from pathlib import Path


class CLI(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        self.exit(3, 'Invalid arguments; see pg_stat_top.sh -h\n')


def arguments():
    parser = CLI(
        prog='pg_stat_top.sh', allow_abbrev=False,
        description='Read Postgres statistics or compare two local snapshots (A then B).',
        epilog='Exit codes: 0 success, 2 target unavailable, 3 invalid arguments or snapshots.',
        usage='''%(prog)s {local,dev} report [--limit N] [--json]
       %(prog)s {local,dev} snapshot NAME
       %(prog)s {local,dev} diff NAME_A NAME_B [--limit N] [--json]''')
    parser.add_argument('target', choices=['local', 'dev'])
    parser.add_argument('command', choices=['report', 'snapshot', 'diff'])
    parser.add_argument('names', nargs='*', metavar='NAME', help='letters, digits, underscores and hyphens')
    parser.add_argument('--limit', type=int, help='rows per section (default 15; families at most 10)')
    parser.add_argument('--json', action='store_true', help='emit the same sections as JSON')
    args = parser.parse_args()
    if (len(args.names) != {'report': 0, 'snapshot': 1, 'diff': 2}[args.command]
            or any(not re.fullmatch(r'[A-Za-z0-9_-]{1,120}', n) for n in args.names)
            or (args.command == 'snapshot' and (args.json or args.limit is not None))
            or (args.limit is not None and args.limit < 1)):
        parser.error('invalid arguments')
    args.limit = args.limit or 15
    return args


# Preserve the full pg_stat_statements key until after checking for counter
# decreases: one queryid can be recorded for several roles or nesting levels.
SQL = '''
SELECT json_build_object(
  'captured', now(), 'dbid', datid, 'stats_reset', stats_reset,
  'size_bytes', pg_database_size(datname), 'blks_hit', blks_hit,
  'blks_read', blks_read, 'deadlocks', deadlocks, 'temp_files', temp_files,
  'statements', (SELECT json_agg(s) FROM (
    SELECT queryid::text, userid, toplevel, stats_since, calls,
           total_exec_time AS total_ms, shared_blks_read, query
    FROM pg_stat_statements WHERE dbid = d.datid
  ) s),
  'functions', (SELECT json_agg(f) FROM (
    SELECT funcid, schemaname || '.' || funcname AS name, calls, total_time AS total_ms
    FROM pg_stat_user_functions
  ) f)
) FROM pg_stat_database d WHERE datname = current_database();
'''

# Utility commands need not be parameterised. Keep only their verb, and
# strip comments and literal values before saving even normalised DML.
LITERALS = re.compile(r"--[^\n]*|/\*.*?(?:\*/|\Z)|'(?:''|\\.|[^'\\])*(?:'|\Z)|"
                      r"(\$(?:[a-zA-Z_]\w*)?\$).*?(?:\1|\Z)", re.S)
IDENT = r'(?:[\w$]+\.)?([\w$]+)'
TABLE = re.compile(r'\b(?:from|join|update|insert\s+into)\s+(?:only\s+|lateral\s+)?' + IDENT, re.I)
FUNCTION = re.compile(r'^(?:(?:select|call)\s+)?' + IDENT + r'\s*\(', re.I)
PROJECTIONS = {'exists', 'count', 'min', 'max', 'sum', 'avg', 'coalesce', 'json_agg', 'jsonb_agg'}


def describe(query):
    text = ' '.join(LITERALS.sub(lambda m: ' ' if m[0].startswith(('--', '/*')) else '?',
                                query or '').split())
    if not re.match(r'^\(*\s*(?:select|with|insert|delete|update|values|call|coalesce)\b', text, re.I):
        verb = re.match('[a-zA-Z]+', text)
        text = verb[0].upper() if verb else '(other)'
    # Search past the preview: Hasura projections can precede FROM by many KB.
    plain = text.replace('"', '')
    match = FUNCTION.search(plain)
    if not match or match[1].lower() in PROJECTIONS:
        match = TABLE.search(plain) or match
    family = match[1].lower() if match else '(other)'
    return family, text if len(text) <= 100 else text[:97] + '...'


def collect(target):
    command = ['docker', 'exec', '-i', 'postgres', 'psql', '-XwqAt', '-v',
               'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres']
    if target == 'dev':
        command = ['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10',
                   'root@dev.tentura.io', ' '.join(command)]
    try:
        result = subprocess.run(command, input=SQL, text=True, capture_output=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        unavailable(target)
    if result.returncode:
        if 'pg_stat_statements' in result.stderr:
            print(f'{target}: pg_stat_statements unavailable; check extension and shared_preload_libraries', file=sys.stderr)
            sys.exit(2)
        unavailable(target)
    try:
        data = json.loads(result.stdout)
    except ValueError:
        unavailable(target)
    for key in ('statements', 'functions'):
        data[key] = data[key] or []
    for row in data['statements']:
        row['family'], row['query'] = describe(row['query'])
    return data


def unavailable(target):
    hint = 'local Docker stack not running or inaccessible' if target == 'local' else 'check SSH and Docker'
    print(f'{target}: postgres unavailable; {hint}', file=sys.stderr)
    sys.exit(2)


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False)
    try:
        with tmp:
            json.dump(data, tmp)
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)
    print(f'Saved {path.name} at {data["captured"]}')


def rank(rows, key, limit):
    return sorted(rows, key=lambda row: row[key], reverse=True)[:limit]


def grouped(rows, key):
    groups = defaultdict(list)
    for row in rows:
        groups[row[key]].append(row)
    return groups


def totals(name, rows):
    return dict(name=name, calls=sum(r['calls'] for r in rows), total_ms=sum(r['total_ms'] for r in rows))


def by_queryid(data):
    result = {}
    for ident, rows in grouped(data['statements'], 'queryid').items():
        result[ident] = dict(queryid=ident, query=rows[0]['query'], family=rows[0]['family'],
                             calls=sum(r['calls'] for r in rows), total_ms=sum(r['total_ms'] for r in rows),
                             shared_blks_read=sum(r['shared_blks_read'] for r in rows))
    return result


def families(rows, limit):
    groups = grouped(rows, 'family')
    return rank([totals(name, group) for name, group in groups.items()], 'total_ms', min(limit, 10))


def focus(rows, limit, include_missing=False):
    groups = []
    for label in ('mr_*', 'person_visible_*', 'beacon_can_read_content', 'user_get_scores'):
        matches = [r for r in rows if re.fullmatch(label.replace('*', '.*'), r['name'].split('.')[-1])]
        if matches:
            groups.append(totals(label, matches))
        elif include_missing:
            groups.append(dict(name=label, calls=None, total_ms=None))
    return groups[:limit]


def mean(row):
    return row['total_ms'] / row['calls'] if row['calls'] else 0


def report(data, limit):
    statements = list(by_queryid(data).values())
    functions = data['functions']
    total = sum(r['total_ms'] for r in statements)
    for row in statements:
        row['mean_ms'] = mean(row)
        row['time_pct'] = 100 * row['total_ms'] / total if total else 0
    blocks = data['blks_hit'] + data['blks_read']
    since = min((r['stats_since'] for r in data['statements']), default=None)
    age = datetime.fromisoformat(data['captured']) - datetime.fromisoformat(since) if since else None
    return dict(captured=data['captured'], size_bytes=data['size_bytes'],
                stats_age_seconds=int(age.total_seconds()) if since else None,
                hit_pct=100 * data['blks_hit'] / blocks if blocks else None,
                deadlocks=data['deadlocks'], temp_files=data['temp_files'], stats_since=since,
                by_total_ms=rank(statements, 'total_ms', limit),
                by_mean_ms=rank([r for r in statements if r['calls'] >= 20], 'mean_ms', limit),
                by_calls=rank(statements, 'calls', limit),
                by_shared_blks_read=rank(statements, 'shared_blks_read', limit),
                functions_by_total_ms=rank(functions, 'total_ms', limit),
                functions_by_calls=rank(functions, 'calls', limit),
                focus=focus(functions, limit, include_missing=True), families=families(statements, limit))


def refuse(reason):
    print(f'Refusing diff: possible counter reset ({reason})', file=sys.stderr)
    sys.exit(3)


def check_counters(old, new, fields, label):
    for field in fields:
        if new[field] < old[field]:
            refuse(f'{label} {field} went DOWN')


def deltas(a, b, section, key):
    fields = ['calls', 'total_ms']
    if key == 'queryid':
        fields.append('shared_blks_read')
        previous = {(r[key], r['userid'], r['toplevel']): r for r in a[section]}
        for row in b[section]:
            old = previous.get((row[key], row['userid'], row['toplevel']))
            if old:
                check_counters(old, row, fields, row[key])
                if old['stats_since'] != row['stats_since']:
                    refuse(f"{row[key]} stats_since changed")
        before, after = by_queryid(a), by_queryid(b)
    else:
        before = {r[key]: r for r in a[section]}
        after = {r[key]: dict(r) for r in b[section]}
    changed = []
    for ident, row in after.items():
        old = before.get(ident)
        if old:
            check_counters(old, row, fields, ident)
            for field in fields:
                row[field] -= old[field]
            if not any(row[f] for f in fields):
                continue
        row['status'] = 'changed' if old else 'new'
        row['mean_ms'] = mean(row)
        row['mean_ratio'] = mean(row) / mean(old) if old and mean(old) and row['calls'] else None
        changed.append(row)
    return changed, sorted(before.keys() - after.keys())


def diff(a, b, limit):
    if datetime.fromisoformat(a['captured']) > datetime.fromisoformat(b['captured']):
        print('Snapshots out of order: supply the earlier snapshot first', file=sys.stderr)
        sys.exit(3)
    if a['statements'] and not b['statements']:
        refuse('all statement counters disappeared')
    if a['dbid'] != b['dbid'] or a['stats_reset'] != b['stats_reset']:
        refuse('database or stats_reset changed')
    check_counters(a, b, ['blks_hit', 'blks_read', 'deadlocks', 'temp_files'], 'database')
    statements, gone = deltas(a, b, 'statements', 'queryid')
    functions, lost = deltas(a, b, 'functions', 'funcid')
    statements.sort(key=lambda r: r['total_ms'], reverse=True)
    new = [r['queryid'] for r in statements if r['status'] == 'new']
    return dict(start=a['captured'], end=b['captured'],
                statements=statements[:limit], functions=rank(functions, 'total_ms', limit),
                focus=focus(functions, limit), families=families(statements, limit),
                new_queryids=new[:limit], new_count=len(new), disappeared_queryids=gone[:limit],
                disappeared_count=len(gone), disappeared_funcids=lost[:limit])


def print_report(target, result):
    hit = result['hit_pct']
    ratio = f'{hit:.2f}%' if hit is not None else 'n/a'
    since = result['stats_since']
    age = timedelta(seconds=result['stats_age_seconds']) if since else 'n/a'
    print(f"{target}/postgres {result['size_bytes']/2**20:.1f} MiB hit={ratio} "
          f"deadlocks={result['deadlocks']} temp_files={result['temp_files']} oldest stats_since={since} (age {age})")
    for key, title in [('by_total_ms', 'Total time'), ('by_mean_ms', 'Mean (calls >= 20)'),
                       ('by_calls', 'Calls'), ('by_shared_blks_read', 'Shared blocks read')]:
        print(f'       calls     total_ms   mean_ms  time%    reads  [{title}] query')
        for r in result[key]:
            print(f"{r['calls']:12} {r['total_ms']:12.1f} {r['mean_ms']:9.3f} {r['time_pct']:6.2f} "
                  f"{r['shared_blks_read']:8}  {r['query']}")
    for key in ('functions_by_total_ms', 'functions_by_calls'):
        print_totals(key, result[key])


def print_diff(target, result):
    print(f"{target}/postgres {result['start']} -> {result['end']}  ratio = interval mean / baseline mean")
    for key in ('statements', 'functions'):
        print(f'     delta_calls   delta_ms  mean_ms   ratio  [{key}] id / description')
        for row in result[key]:
            ratio = '-' if row['mean_ratio'] is None else f"{row['mean_ratio']:.2f}x"
            marker = 'NEW' if row['status'] == 'new' else ''
            print(f"{marker:3} {row['calls']:12} {row['total_ms']:10.2f} {row['mean_ms']:8.3f} {ratio:>7}  "
                  f"{row.get('queryid', row.get('funcid'))} {row.get('query', row.get('name'))}")
    for status in ('new', 'disappeared'):
        print(f"[{status} queryids: {result[status + '_count']}]", *result[status + '_queryids'])
    if result['disappeared_funcids']:
        print('[disappeared funcids]', *result['disappeared_funcids'])


def print_totals(label, rows):
    print(f'       calls     total_ms  [{label}]')
    for row in rows:
        if row['calls'] is None:
            print(f"          --           --  {row['name']} (not tracked)")
            continue
        print(f"{row['calls']:12} {row['total_ms']:12.2f}  {row['name']}")


def main():
    args = arguments()
    root = Path(os.environ.get('TMPDIR') or '/tmp') / 'pg_stat_top' / args.target
    paths = [root / (name + '.json') for name in args.names]
    if args.command == 'diff':
        a, b = [json.loads(path.read_text()) for path in paths]
        result = diff(a, b, args.limit)
    else:
        data = collect(args.target)
        if args.command == 'snapshot':
            return save(paths[0], data)
        result = report(data, args.limit)
    if args.json:
        print(json.dumps(dict(target=args.target, **result)))
    else:
        (print_diff if args.command == 'diff' else print_report)(args.target, result)
        print_totals('focus', result['focus'])
        print_totals('families', result['families'])


os.umask(0o077)
try:
    main()
except BrokenPipeError:
    sys.exit(0)
except (OSError, ValueError, KeyError, TypeError) as error:
    print(f'Cannot read statistics or snapshot ({type(error).__name__})', file=sys.stderr)
    sys.exit(3)
PY
