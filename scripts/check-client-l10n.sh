#!/usr/bin/env bash
# Verify localization generation without requiring the task patch to be staged.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../packages/client"
snapshot=$(mktemp -d)
trap 'rm -rf -- "$snapshot"' EXIT

tracked_diff() {
  git diff --binary --no-color --no-ext-diff --no-relative --no-textconv
}

tracked_diff > "$snapshot/before"
flutter gen-l10n
tracked_diff > "$snapshot/after"
diff -u --label 'tracked diff before gen-l10n' --label 'tracked diff after gen-l10n' \
  "$snapshot/before" "$snapshot/after"
