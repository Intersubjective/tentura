#!/usr/bin/env bash
# Compare the palette migration with its landing base (main by default).
set -euo pipefail
export LC_ALL=C
cd "$(git rev-parse --show-toplevel)"

base=$(git rev-parse --verify "${1:-main}^{commit}")
result=0

source_diff() {
  git diff --no-color --no-ext-diff -U0 "$base" -- "$@" || return
  # Alloy may run the gate before adding new files to the index.
  git ls-files --others --exclude-standard -z -- "$@" |
    while IFS= read -r -d '' path; do
      git diff --no-index --no-color --no-ext-diff -U0 -- /dev/null "$path" ||
        { status=$?; (( status == 1 )) || return "$status"; }
    done
}

# After this gate lands in the base, the one-time outline and reuse audit is
# complete. Keep checking new literals against the current base.
if ! git cat-file -e "$base:packages/client/test/architecture/palette_consumer_migration_test.dart" 2>/dev/null; then
  if consumers=$(git grep -lE '\.outline(Variant)?\b' "$base" -- \
      packages/client/lib ':!packages/client/lib/design_system'); then
    consumers=$(sed "s/^$base://" <<< "$consumers" | sort -u)
  else
    status=$?
    (( status == 1 )) || exit "$status"
  fi

  changed=$(git diff --name-only "$base" -- packages/client/lib | sort -u)
  missing=$(comm -23 <(printf '%s\n' "$consumers" | sed '/^$/d') \
      <(printf '%s\n' "$changed" | sed '/^$/d'))
  if [[ -n "$missing" ]]; then
    printf 'Outline consumers from the base missing from the migration diff:\n%s\n' "$missing" >&2
    result=1
  fi

  # The palette migration uses the existing classes. The Field class was
  # renamed by a prerequisite that can still be ahead of the landing base.
  classes=$(source_diff packages/client/lib |
    awk '
      /^\+\+\+ b\// { path = substr($0, 7) }
      /^\+[[:space:]]*((abstract|base|final|interface|mixin|sealed)[[:space:]]+)*class[[:space:]]/ {
        if (path == "packages/client/lib/design_system/tentura_field_colors.dart" &&
            $0 == "+class TenturaFieldColors extends ThemeExtension<TenturaFieldColors> {") next
        print path ": " substr($0, 2)
      }
    ')
  if [[ -n "$classes" ]]; then
    printf 'New class declarations in the palette migration:\n%s\n' "$classes" >&2
    result=1
  fi
fi

changes=$(source_diff \
  packages/client/lib/features packages/client/lib/ui)
if hits=$(rg '^\+.*Color\(0x' <<< "$changes"); then
  printf 'Added hex colour literals in feature or shared UI code:\n%s\n' "$hits" >&2
  result=1
else
  status=$?
  (( status == 1 )) || exit "$status"
fi

exit "$result"
