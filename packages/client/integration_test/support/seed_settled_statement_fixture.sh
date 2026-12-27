#!/usr/bin/env bash
# Seed a pair of disposable accounts whose author wrote about the other one
# longer ago than the server's 7-day pause between two submissions about the
# same person, so that the author may edit it. Prints "<author> <helper>".
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
api=http://127.0.0.1:2080
text='They restored the backups with me.'
cookies="$(mktemp)"
trap 'rm -f -- "$cookies"' EXIT

post() { # path body [bearer]
  curl --fail --silent --show-error --max-time 10 \
    -b "$cookies" -c "$cookies" -H 'Content-Type: application/json' \
    ${3:+-H "Authorization: Bearer $3"} -d "$2" "$api$1"
}

pair="$(post /_qa/integration/bootstrap \
  "$(jq -nc --arg runId "settled-statement-$(date +%s%N)" '{runId: $runId}')" \
  "$QA_AUTH_TOKEN")"
author="$(jq -er '.authorEmail' <<<"$pair")"
helper="$(jq -er '.helperEmail' <<<"$pair")"

post /api/v2/auth/email/test-login \
  "$(jq -nc --arg email "$author" '{email: $email}')" >/dev/null
token="$(post /api/v2/session/access-token '{}' | jq -er '.access_token')"
# shellcheck disable=SC2016 # GraphQL variables, not the shell's.
post /api/v2/graphql "$(jq -nc --arg text "$text" \
  --arg subjectId "$(jq -er '.helperUserId' <<<"$pair")" '{
    query: "mutation($subjectId: String!, $text: String!, $submissionKey: String!) { statementSubmit(subjectId: $subjectId, text: $text, submissionKey: $submissionKey) { statementId } }",
    variables: {subjectId: $subjectId, text: $text, submissionKey: "settled"}
  }')" "$token" | jq -e '.data.statementSubmit.statementId' >/dev/null

# The API has no way to write in the past. Only this author is touched.
setting() { sed -n "s/^$1=//p" "$root/.env" | tail -n 1; }
port="$(setting POSTGRES_PORT)"
database="$(docker ps -q --filter "publish=${port:-5432}")"
user="$(setting POSTGRES_USERNAME)"
name="$(setting POSTGRES_DBNAME)"
aged="$(docker exec -i "$database" psql -XqAt -v ON_ERROR_STOP=1 \
  -U "${user:-postgres}" -d "${name:-postgres}" \
  -v author_id="$(jq -er '.authorUserId' <<<"$pair")" <<'SQL'
WITH aged AS (
  UPDATE public.statement_reservation
  SET created_at = created_at - interval '8 days'
  WHERE author_id = :'author_id'
  RETURNING 1
)
SELECT count(*) FROM aged;
SQL
)"
[[ "$aged" == 1 ]]

printf '%s %s\n' "$author" "$helper"
