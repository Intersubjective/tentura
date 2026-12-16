#!/usr/bin/env bash
# Replay real MCP/GraphQL reads through the client, even when a server
# assertion fails. Standalone Flutter runs do not require a database.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.."
capture=$(mktemp -d)
trap 'rm -rf -- "$capture"' EXIT
server_rc=0
TENTURA_ACTIVITY_CAPTURE="$capture" scripts/run_tests.sh server-files \
  test/architecture/agent_activity_localization_test.dart \
  test/agent/activity/agent_operations_list_pg_test.dart \
  test/agent/activity/agent_operation_undo_pg_test.dart \
  --name='server leaves removed person|draft creations identify|draft history follows|cursor after 50 newer|phantom effects distinguish|only arrange, pin, unpin|tentura_field_(pin|unpin) undo' || server_rc=$?
for scenario in drafts history; do
  if [[ ! -s "$capture/$scenario.json" ]]; then
    echo "Missing GraphQL activity capture: $scenario" >&2
    exit 2
  fi
done
client_rc=0
scripts/run_tests.sh client-files \
  test/features/credentials/connected_assistants_activity_test.dart \
  --plain-name='Assistant activity history' \
  "--dart-define=ACTIVITY_CAPTURE=$capture" || client_rc=$?
if (( server_rc != 0 )); then exit "$server_rc"; fi
exit "$client_rc"
