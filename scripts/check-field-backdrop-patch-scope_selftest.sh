#!/usr/bin/env bash
# Exercise the scope check against a real index and working tree, without
# touching the caller's checkout or recording a commit.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
base=$(git log -1 --format=%H --grep='^tentura-')
objects=$(git rev-parse --path-format=absolute --git-path objects)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

git init --quiet "$fixture"
printf '%s\n' "$objects" > "$fixture/.git/objects/info/alternates"
git -C "$fixture" update-ref --no-deref HEAD "$base"
git -C "$fixture" restore --source=HEAD --staged --worktree -- packages/client/lib
mkdir "$fixture/scripts"
cp scripts/check-field-backdrop-patch-scope.sh "$fixture/scripts/"
cd "$fixture"

check=scripts/check-field-backdrop-patch-scope.sh
backdrop=packages/client/lib/features/constellation/ui/widget/constellation_field_topo_backdrop.dart
other=packages/client/lib/main.dart
extra=packages/client/lib/scope_probe.dart

expect_rejection() {
  local output
  if output=$(bash "$check" 2>&1) || ! grep -Fxq -- "$1" <<< "$output"; then
    printf 'Expected the scope check to reject and report %s; got:\n%s\n' "$1" "$output" >&2
    exit 1
  fi
}

expect_rejection '(no changed files)'

# With the task base at HEAD, the old commit range missed this edit.
printf '\n// Scope probe\n' >> "$backdrop"
mkdir -p packages/client/test
: > packages/client/test/scope_probe.dart
bash "$check"

git add -- "$backdrop"
bash "$check"

printf '\n// Out-of-scope edit\n' >> "$other"
expect_rejection "$other"
git add -- "$other"
git restore --source=HEAD --worktree -- "$other"
expect_rejection "$other"
git restore --source=HEAD --staged -- "$other"

: > "$extra"
expect_rejection "$extra"
printf 'Field backdrop scope checks passed.\n'
