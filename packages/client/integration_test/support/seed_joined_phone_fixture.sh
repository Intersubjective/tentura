#!/usr/bin/env bash
# Provision two failed automatic links on the local integration stack. The
# real worker publishes the notices and the browser reads/acknowledges them.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
run_id="joined-phone-$(date +%s%N)"
bootstrap() {
  curl --fail --silent --show-error --max-time 10     -H "Authorization: Bearer $QA_AUTH_TOKEN"     -H 'Content-Type: application/json'     -d "$1" http://127.0.0.1:2080/_qa/integration/bootstrap
}

first="$(bootstrap "$(jq -nc --arg runId "$run_id" '{runId: $runId}')")"
owner_email="$(jq -er '.authorEmail' <<<"$first")"
second="$(bootstrap "$(jq -nc --arg runId "$run_id-second"   --arg authorEmail "$owner_email" '{runId: $runId, authorEmail: $authorEmail}')")"

# Put due jobs at the terminal retry count instead of depending on racing a
# real signup against the worker or waiting for its production backoff.
docker compose --project-directory "$root" exec -T postgres psql   -X -q -U "${POSTGRES_USERNAME:-postgres}" -d "${POSTGRES_DBNAME:-postgres}"   -v ON_ERROR_STOP=1   -v owner_id="$(jq -er '.authorUserId' <<<"$first")"   -v first_joiner="$(jq -er '.helperUserId' <<<"$first")"   -v second_joiner="$(jq -er '.helperUserId' <<<"$second")"   >/dev/null <<'SQL'
BEGIN;
SET LOCAL lock_timeout = '60s';
SELECT pg_advisory_xact_lock(hashtextextended('owner_graph:' || :'owner_id', 4242));
SELECT set_config('tentura.owner_scopes', jsonb_build_array(:'owner_id'::text)::text, true);

WITH fixture(name, joiner) AS (
  VALUES ('Анна Соседка', :'first_joiner'), ('Борис Сосед', :'second_joiner')
), inserted AS (
  INSERT INTO public.phantom (id, owner_id, display_name)
  SELECT 'PH' || substr(md5(:'owner_id' || joiner), 1, 12), :'owner_id', name
  FROM fixture
  RETURNING id, display_name
)
INSERT INTO public.phantom_merge_job (id, phantom_id, owner_id, user_id, origin, invitation_id, attempts)
SELECT 'PM' || substr(md5(id), 1, 12), id, :'owner_id', joiner, 2,
       'I' || substr(md5(id), 1, 12), 10
FROM inserted JOIN fixture ON name = display_name;
COMMIT;
SQL

printf '%s\n' "$owner_email"
