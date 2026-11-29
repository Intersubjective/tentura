#!/usr/bin/env bash
# Run both affected profiles without reusing a previous green snapshot.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

run_affected() {
  AFFECTED_FULL=1 "$ROOT/scripts/run_tests.sh" "$1" 2>&1 | awk '
    /\[E\]|Failing tests:/ { context = 8 }
    /All tests passed!|Some tests failed|failed chunks:/ { if (context == 0) print }
    context > 0 { print; context-- }
  '
}

server_status=0
client_status=0
run_affected server-affected || server_status=$?
run_affected client-affected || client_status=$?
printf 'server-affected exit %s\nclient-affected exit %s\n' "$server_status" "$client_status"
(( server_status == 0 && client_status == 0 ))
