#!/usr/bin/env bash
# Run before Alloy records the Field backdrop patch. Pass the original base
# explicitly if running after the patch has been recorded.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
base=${1:-$(git log -1 --format=%H --grep='^tentura-')}
if [[ -z "$base" ]]; then
  echo 'No task base found; pass the task base commit explicitly.' >&2
  exit 1
fi

# Compare the base with the index and the working tree, not just HEAD.
# Retain a path if it differs in either layer, even if the other reverts it.
staged=$(git diff --cached --no-renames --name-only "$base" -- packages/client/lib)
working=$(git diff --no-renames --name-only -- packages/client/lib)
untracked=$(git ls-files --others --exclude-standard -- packages/client/lib)
paths=$(printf '%s\n%s\n%s\n' "$staged" "$working" "$untracked" | sed '/^$/d' | sort -u)
expected=packages/client/lib/features/constellation/ui/widget/constellation_field_topo_backdrop.dart
if [[ "$paths" != "$expected" ]]; then
  printf 'Expected only %s; found:\n%s\n' "$expected" "${paths:-(no changed files)}" >&2
  exit 1
fi
