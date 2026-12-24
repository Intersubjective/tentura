#!/usr/bin/env bash
# `flutter` for the mutation tool: same defines as scripts/run_tests.sh client-files
if [[ "${1:-}" == test ]]; then shift; exec flutter test --dart-define=ENV=test --dart-define-from-file=env/test.env "$@"; fi
exec flutter "$@"
