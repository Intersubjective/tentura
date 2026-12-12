#!/usr/bin/env bash
# Check the MCP fixture in Postgres, then feed the author's actual before/after
# GraphQL rows into the client tests. Run both layers even on the red baseline.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.."
capture=$(mktemp)
trap 'rm -f -- "$capture"' EXIT
server_rc=0
TENTURA_TEST_BLOCKED_WIRE_CAPTURE="$capture" scripts/run_tests.sh server-files \
  --reporter expanded \
  --name '^(the author blocks only|refuses (a test account|an ordinary account|an unknown Request ID|a Post ID)|only QA discovery advertises a dedicated Blocked|the dedicated Blocked fixture|the Blocked fixture is reachable)' \
  test/agent/dev/dev_participant_blocked_pg_test.dart \
  test/agent/dev/dev_mcp_tools_list_pg_test.dart \
  test/agent/dev/dev_mcp_instructions_pg_test.dart \
  test/agent/dev/dev_mcp_route_pg_test.dart || server_rc=$?
if [[ ! -s "$capture" ]]; then
  echo 'The server test did not capture the author’s participant reads.' >&2
  exit 2
fi
client_rc=0
scripts/run_tests.sh client-files --reporter expanded \
  "--dart-define=BLOCKED_PARTICIPANT_WIRE=$(cat "$capture")" \
  test/features/beacon_view/blocked_participant_read_path_test.dart || client_rc=$?
if (( server_rc != 0 )); then exit "$server_rc"; fi
exit "$client_rc"
