#!/usr/bin/env bash
# Forwarding may still need the shared disclosure after closure stops using it.
set -euo pipefail
cd "$(dirname "$0")/../../packages/client/lib"
notice=help_tag_visibility_notice.dart
imports=$(grep -rnE --include='*.dart' '^[[:space:]]*(import|export)[[:space:]].*help_tag_visibility_notice\.dart' . || test "$?" = 1)
if grep -q '^\./features/closure/' <<< "$imports"; then
  echo "Closure still uses the help-tag disclosure: $imports" >&2
  exit 1
fi
if [[ -n "$imports" && ! -f "ui/widget/$notice" ]]; then
  echo "The shared disclosure is still required: $imports" >&2
  exit 1
fi
