#!/usr/bin/env bash
# Proves git diff --name-status tab separators are not matched by grep -E '\t'.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

migration_dir=packages/server/lib/data/database/migration
maomk=$(git log -1 --format=%H --grep='^tentura-maomk:')
if [[ -z "$maomk" ]]; then
  echo 'Need tentura-maomk commit to sample tab-separated name-status output.' >&2
  exit 2
fi
base=$(git rev-parse "${maomk}^")
# Keep the fixture independent of later migrations in HEAD or the worktree.
status=$(git diff --name-status "$base" "$maomk" -- "$migration_dir" | LC_ALL=C sort)

if [[ -z "$status" ]]; then
  echo "No migration diff between $base and $maomk." >&2
  exit 2
fi

# Alloy's broken inline check used single-quoted ERE where \t is not a tab.
if printf '%s\n' "$status" | grep -qE '^A\t.*m0410\.dart$'; then
  echo 'grep -qE with single-quoted \\t must not match tab-separated status.' >&2
  exit 1
fi

# Literal tabs (acceptance evidence).
printf '%s\n' "$status" | grep -Fxq $'A\t'"$migration_dir"'/m0410.dart'
printf '%s\n' "$status" | grep -Fxq $'M\t'"$migration_dir"'/_migrations.dart'
test "$(printf '%s\n' "$status" | sed '/^$/d' | wc -l)" -eq 2

bash scripts/check-access-plan-migration-scope.sh "$base" "$maomk"
