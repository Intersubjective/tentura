#!/usr/bin/env bash
# Pass the original task base explicitly if running after Alloy records the patch.
# An optional second revision checks a historical patch instead of the worktree.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
base=${1:-$(git log -1 --format=%H --grep='^tentura-')}
if [[ -z "$base" ]]; then
  echo 'No task base found; pass the task base commit explicitly.' >&2
  exit 1
fi

revisions=("$base")
if [[ $# -ge 2 ]]; then
  revisions+=("$2")
fi

migration_dir=packages/server/lib/data/database/migration
status=$(git diff --name-status "${revisions[@]}" -- "$migration_dir" | LC_ALL=C sort)
expected=$(printf 'A\t%s/m0410.dart\nM\t%s/_migrations.dart' "$migration_dir" "$migration_dir")
if [[ "$status" != "$expected" ]]; then
  printf 'Expected migration scope:\n%s\nActual migration scope:\n%s\n' "$expected" "$status" >&2
  exit 1
fi

git diff --exit-code "${revisions[@]}" -- hasura packages/client
