#!/usr/bin/env bash
# Repository-level contracts that cannot be observed in the widget tree.
set -euo pipefail
cd "$(dirname "$0")/.."

base=${1:-$(git log -1 --format=%H --grep='^tentura-')}
client=packages/client
component=$client/lib/design_system/components/tentura_filter_chip_row.dart
status=0
check() {
  local description=$1
  shift
  if "$@"; then
    printf 'PASS: %s\n' "$description"
  else
    printf 'FAIL: %s\n' "$description" >&2
    status=1
  fi
}

check 'English and Russian catalogs define every Posts summary' python3 - <<'PY'
import json
from pathlib import Path

missing = []
for locale in ('en', 'ru'):
    path = Path(f'packages/client/l10n/app_{locale}.arb')
    catalog = json.loads(path.read_text(encoding='utf-8'))
    for suffix in ('Active', 'Drafts', 'Mine', 'Archived'):
        key = f'postsSummary{suffix}'
        value = catalog.get(key)
        if not isinstance(value, str) or not value.strip():
            missing.append(f'{path}: missing or empty {key}')
if missing:
    raise SystemExit('\n'.join(missing))
PY
check 'flutter gen-l10n leaves tracked files unchanged' timeout 90s bash scripts/check-client-l10n.sh
check 'shared filter row lives in the design system' test -f "$component"
check 'Posts no longer expose a chat pane or its placeholder' bash scripts/test_posts_pane_removal.sh

no_private_requests_row() {
  local result=0
  grep -rn --include='*.dart' '_MyWorkFilterChips' "$client/lib" || result=$?
  [[ $result == 1 ]]
}
check 'the private Requests filter row is not reintroduced' no_private_requests_row
check 'no parallel Widget subclass is added' python3 scripts/new_widgets_report.py --forbid-additions "$base"

no_feature_filter_chip_copy() {
  local result=0
  # Other features already have unrelated chips (e.g. CapabilityTagFilterChip).
  grep -rEn --include='*.dart' 'class .*FilterChip.*extends' \
    "$client/lib/features/my_work" "$client/lib/features/inbox" || result=$?
  [[ $result == 1 ]]
}
check 'Requests and Posts have no private filter-chip widgets' no_feature_filter_chip_copy

check 'shared filter row build signature and item typedef are unchanged' python3 - "$base" "$component" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

base, path = sys.argv[1:]
before = subprocess.check_output(['git', 'show', f'{base}:{path}'], text=True, timeout=15)
after = Path(path).read_text(encoding='utf-8')
for name, pattern in (
    ('TenturaFilterChipItem', r'typedef\s+TenturaFilterChipItem\b[^;]+;'),
    ('TenturaFilterChipRow.build', r'Widget\s+build\s*\(.*?\}\s*\)(?=\s*(?:\{|=>))'),
):
    signatures = [re.search(pattern, source, re.S) for source in (before, after)]
    if None in signatures or re.sub(r'\s+', '', signatures[0][0]) != re.sub(r'\s+', '', signatures[1][0]):
        raise SystemExit(f'{path}: {name} differs from {base}')
PY

exit "$status"
