#!/usr/bin/env bash
# Detect tracked changes caused by codegen, not edits already in the task patch.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../packages/client"
snapshot=$(mktemp -d)
trap 'rm -rf -- "$snapshot"' EXIT

credentials_diff() {
  git diff --binary --no-color --no-ext-diff --no-relative --no-textconv \
    -- lib/features/credentials/
}

credentials_diff > "$snapshot/before"
dart run build_runner build -d
credentials_diff > "$snapshot/after"
diff -u --label 'credentials diff before codegen' --label 'credentials diff after codegen' \
  "$snapshot/before" "$snapshot/after"
