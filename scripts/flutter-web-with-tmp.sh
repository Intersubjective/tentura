#!/usr/bin/env bash
# Flutter-compatible entry point for the Linux VS Code web configurations.
set -euo pipefail

# The Flutter debug adapter inherits FLUTTER_ROOT from its SDK launcher.
flutter=flutter
if [[ -n "${FLUTTER_ROOT:-}" ]]; then
  flutter="$FLUTTER_ROOT/bin/flutter"
fi
exec bash "$(dirname "${BASH_SOURCE[0]}")/with_web_compiler_tmp.sh" "$flutter" "$@"
