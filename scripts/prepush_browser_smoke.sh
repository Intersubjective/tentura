#!/usr/bin/env bash
# Real browser journeys that must be green before every push.
# Usage: scripts/prepush_browser_smoke.sh   (see docs/local-integration-tests.md)
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
trap 'exit 130' INT

journeys=(
  request_lifecycle_create_forward_inbox_test
  request_lifecycle_offer_admit_chat_test
  invitee_journey_web_test
  post_chat_message_link_test
  room_message_actions_web_test
  request_detail_back_navigation_web_test
  realtime_visibility_recovery_web_test
  constellation_field_cold_reload_frames_every_node_test
)

# The runner reuses whatever serves :2080, so it would test that server's code.
# Only curl's "connection refused" (7) means the port is free.
rc=0
curl -s -o /dev/null -m 3 http://127.0.0.1:2080/health || rc=$?
if (( rc != 7 )); then
  cat >&2 <<'MESSAGE'
browser-smoke: something already answers on port 2080. It may run another
checkout's code, so no journey was started. It was not stopped (it may be the
owner's server). Push from the other x86 host instead.
MESSAGE
  exit 1
fi

results=()
failed=0
for journey in "${journeys[@]}"; do
  started=$SECONDS
  rc=0
  scripts/run_client_integration_web_local.sh "integration_test/$journey.dart" || rc=$?
  elapsed=$((SECONDS - started))
  case $rc in
    0) status=PASS ;;
    124) status='timed out' ;;
    *) status="FAIL (exit $rc)" ;;
  esac
  (( rc == 0 )) || failed=1
  results+=("$journey | $status | $((elapsed / 60))m $((elapsed % 60))s")
done

printf '\nBrowser smoke\n'
printf '%s\n' "${results[@]}"
exit "$failed"
