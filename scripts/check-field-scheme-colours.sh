#!/usr/bin/env bash
# Field and graph colours must come from their semantic roles.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

status=0
grep -rnE 'tertiary|\.secondary' \
  packages/client/lib/features/constellation \
  packages/client/lib/features/graph || status=$?

case "$status" in
  0)
    echo 'Field and graph still reference legacy scheme colours.' >&2
    exit 1
    ;;
  1) exit 0 ;;
  *) exit "$status" ;;
esac
