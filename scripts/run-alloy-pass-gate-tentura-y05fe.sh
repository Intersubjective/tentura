#!/usr/bin/env bash
set -euo pipefail

# Pass gate for tentura-y05fe: run the invite title layout widget test in the
# primary checkout so implementation edits under packages/client/lib apply.
# Do not use git archive here — an archived tree with only the test file copied
# in would always exercise the shipped #1471 title code (8287a7f6d).
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAYOUT_TEST=packages/client/test/features/invite_genealogy/invite_genealogy_title_layout_test.dart
cd "$ROOT"
exec scripts/run_tests.sh client-files "$LAYOUT_TEST" "$@"