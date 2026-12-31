#!/usr/bin/env bash
# Offline only: source is a template, never a connection/restore target.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
version=$(awk '/^version:/{split($2,v,"+"); print v[1]}' packages/client/pubspec.yaml)
export V05_FLOOR=${V05_FLOOR-$version}
if [[ ! $V05_FLOOR =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ${MIN_CLIENT_VERSION:-$V05_FLOOR} != "$V05_FLOOR" ]]; then
  echo 'Invalid floor or conflicting MIN_CLIENT_VERSION' >&2
  exit 2
fi
export MIN_CLIENT_VERSION=$V05_FLOOR
case ${1-} in
  --check-floor) exit 0 ;;
  '') ;;
  *) exit 2 ;;
esac

export DOCKER_HOST=unix:///var/run/docker.sock
unset DOCKER_CONTEXT
pg() { docker exec -i postgres "$@"; }
sql() { pg psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d "$@"; }
root=$(mktemp -d /tmp/tentura-v05.XXXXXXXXXX)
cd "$root"
repo=$OLDPWD
owned=()
hasura=''
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ -n $hasura ]]; then docker rm -f "$hasura" >/dev/null || rc=1; fi
  for db in "${owned[@]}"; do
    pg dropdb -U postgres --force "$db" || rc=1
  done
  rm -rf -- "$root"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
prefix=v05_$(openssl rand -hex 12)
upgrade=${prefix}_upgrade
clean=${prefix}_clean
restore=${prefix}_restore
create() {
  pg createdb -U postgres -T "$2" "$1"
  owned+=("$1")
}
# One exact count per application table, including empty and newly created
# tables. Never print data, even if a historical migration fails on a row.
counts() {
  sql "$1" <<'SQL' | LC_ALL=C sort -t '|' -k1,1
SELECT format('SELECT %L, count(*) FROM public.%I',tablename,tablename)
FROM pg_tables WHERE schemaname='public'
UNION ALL
SELECT format('SELECT %L, count(*) FROM %I.%I',schemaname||'.'||tablename,schemaname,tablename)
FROM pg_tables WHERE schemaname NOT IN ('public','information_schema') AND schemaname !~ '^pg_'
\gexec
SQL
}
stage() {
  local oid
  oid=$(sql "$1" -c 'SELECT oid FROM pg_database WHERE datname=current_database()')
  (cd "$repo/packages/server" && dart test/statement_search/v05_migrate.dart "$1" "$oid" "$2") >migration.log 2>&1 || {
    echo "$2 failed on ${1##*_}" >&2
    grep -E '^(test/statement_search/v05_migrate.dart:|Bad state: (Schema version mismatch|Effective floor mismatch|Field backfill did not converge|Unexpected database|Trust configuration changed))' migration.log >&2 || :
    return 1
  }
  grep -E '^(schema=|Field backfill processed=)' migration.log
}

# Execute the production Hasura predicates for every existing viewer. Keep
# the score input fixed at empty (like installEmptyMeritRankScores): the
# shared MeritRank instance must never receive the copied users' IDs.
access() {
  sql "$1" -v upgraded="$2" <<'SQL' | LC_ALL=C sort
BEGIN;
-- Some snapshots already have exact (text) overloads of pgmer2's functions.
-- Shadow both variants only inside this rolled-back transaction.
DO $$
BEGIN
  IF to_regprocedure('public.mr_mutual_scores(text,text)') IS NOT NULL THEN
    ALTER FUNCTION public.mr_mutual_scores(text,text) RENAME TO v05_saved_mutual;
  END IF;
  IF to_regprocedure('public.mr_node_score(text,text,text)') IS NOT NULL THEN
    ALTER FUNCTION public.mr_node_score(text,text,text) RENAME TO v05_saved_node;
  END IF;
END $$;
CREATE FUNCTION public.mr_mutual_scores(text, text)
RETURNS TABLE(src text, dst text, score_value_of_dst float8, score_value_of_src float8,
              score_cluster_of_dst int, score_cluster_of_src int)
LANGUAGE sql STABLE AS 'SELECT NULL::text,NULL::text,0::float8,0::float8,0,0 WHERE false';
CREATE FUNCTION public.mr_node_score(text, text, text)
RETURNS TABLE(src text, dst text, score_value_of_dst float8, score_value_of_src float8,
              score_cluster_of_dst int, score_cluster_of_src int)
LANGUAGE sql STABLE AS 'SELECT NULL::text,NULL::text,0::float8,0::float8,0,0 WHERE false';
SELECT 'content', v.id, b.id
FROM public."user" v CROSS JOIN public.beacon b
WHERE public.beacon_get_can_read_content(b, json_build_object('x-hasura-user-id',v.id));
SELECT 'profile', v.id, u.id
FROM public."user" v CROSS JOIN public."user" u
WHERE NOT public.user_hidden_for_viewer(u, json_build_object('x-hasura-user-id',v.id));
\if :upgraded
-- Newly computed columns on existing tables must not bypass the row filters.
-- Keep this check inside the same fixed-score transaction. Never emit a name.
DO $$
BEGIN
  IF EXISTS (
    SELECT FROM public."user" v CROSS JOIN public.beacon b
    CROSS JOIN LATERAL (VALUES
      (public.beacon_get_lineage_parent_beacon_id(b,json_build_object('x-hasura-user-id',v.id))),
      (public.beacon_get_lineage_root_beacon_id(b,json_build_object('x-hasura-user-id',v.id)))
    ) link(id)
    WHERE link.id IS NOT NULL AND public.beacon_can_read_content(link.id,v.id) IS NOT TRUE
  ) OR EXISTS (
    SELECT FROM public."user" v CROSS JOIN public.beacon_forward_edge e
    WHERE (v.id <> e.sender_id AND public.blocked_forward_recipient_name(
        e,json_build_object('x-hasura-user-id',v.id)) IS NOT NULL)
       OR (v.id <> e.recipient_id AND public.blocked_request_author_name(
        e,json_build_object('x-hasura-user-id',v.id)) IS NOT NULL)
  ) OR EXISTS (
    SELECT FROM public."user" v CROSS JOIN public."user" u
    WHERE public.user_get_shares_active_context(u,json_build_object('x-hasura-user-id',v.id))
      AND public.block_hides(v.id,u.id)
  ) THEN RAISE EXCEPTION 'Unexpected computed field disclosure'; END IF;
END $$;
\endif
ROLLBACK;
SQL
}

# Use a fresh metadata catalog, never the source's remote schemas, webhooks
# or scheduled jobs. No API (and hence no remote schema) on the real copy.
# Full metadata, including the remote schema, belongs to the synthetic stack.
metadata() {
  create "${prefix}_meta" template0
  local port secret password url
  port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
  secret=$(openssl rand -hex 32)
  password=$(jq -rn --arg p "${POSTGRES_PASSWORD:-password}" '$p|@uri')
  url="postgres://postgres:$password@127.0.0.1:5432"
  # HASURA_GRAPHQL_DATABASE_URL would auto-create a source named default.
  # Replacing it with postgres then drops the old source's event catalog.
  # Attach the snapshot once, under its real source name, and never deliver
  # even a pre-existing scheduled event from the copy.
  hasura=$(docker run --pull=never -d --network host --log-driver none \
    -e HASURA_GRAPHQL_SERVER_HOST=127.0.0.1 -e HASURA_GRAPHQL_SERVER_PORT="$port" \
    -e HASURA_GRAPHQL_INFER_FUNCTION_PERMISSIONS=false \
    -e HASURA_GRAPHQL_EXPERIMENTAL_FEATURES=streaming_subscriptions,remove_empty_subscription_responses \
    -e HASURA_GRAPHQL_ADMIN_SECRET="$secret" -e HASURA_GRAPHQL_ENABLE_TELEMETRY=false \
    -e HASURA_GRAPHQL_METADATA_DATABASE_URL="$url/${prefix}_meta" \
    -e HASURA_GRAPHQL_DISABLE_EVENT_PROCESSING=true -e V05_SOURCE_URL="$url/$upgrade" \
    hasura/graphql-engine:v2.51.11)
  url="http://127.0.0.1:$port"
  for _ in {1..60}; do
    curl -q --noproxy '*' -fs --max-time 2 "$url/healthz" >/dev/null && break
    sleep 1
  done
  jq -e '(.metadata|del(.remote_schemas)) as $m |
    select(($m.sources|length)==1 and $m.sources[0].configuration.connection_info.database_url=={"from_env":"HASURA_GRAPHQL_DATABASE_URL"}) |
    {type:"replace_metadata",args:{allow_inconsistent_metadata:false,metadata:$m}} |
    .args.metadata.sources[0].configuration.connection_info.database_url.from_env="V05_SOURCE_URL"' \
    "$repo/hasura/metadata.json" >metadata.json
  # Compare every role's row filters, not only the tables covered by the
  # viewer matrix. The one additional read surface since 0228 is restricted
  # to the Post draft owner. Fail closed on any other new or changed filter.
  jq -e --slurpfile previous previous-filters '
    def scope: {table,role,filter:.permission.filter};
    def fields: .permission as $p | .table.name as $name |
      [($p.columns[], $p.computed_fields[]?, (if $p.allow_aggregations then "*" else empty end))
        | "\($name).\(.)"];
    [.args.metadata.sources[0].tables[] as $t | $t.select_permissions[]? |
      {table:$t.table, role, permission}] as $current |
    ($previous[0] | length > 0) and
    (($current | map(scope)) - ($previous[0] | map(scope)) -
      [{table:{schema:"public",name:"post_draft_attachment"},role:"user",
        filter:{beacon:{user_id:{_eq:"X-Hasura-User-Id"},status:{_eq:3},kind:{_eq:1}}}}] == []) and
    all($current[]; . as $new |
      all($previous[0][] | select(.table==$new.table and .role==$new.role);
        (($new|fields) - fields - (if $new.role=="user" then [
          "beacon.deadline_date", "beacon.hero_icon_id", "beacon.hero_color_id",
          "beacon.expires_at", "beacon.post_lifetime_hours", "invitation.phantom_id",
          "beacon.lineage_parent_beacon_id", "beacon.lineage_root_beacon_id",
          "user.shares_active_context", "beacon_forward_edge.blocked_recipient_name",
          "beacon_forward_edge.blocked_request_author_name"] else [] end)) == []))
  ' metadata.json >/dev/null
  echo "prior role filters and fields checked: $(jq length previous-filters)"
  # Bind the role permissions to the same functions used in access(). Also
  # reject cross-owner invitations and Activity reads before applying them.
  jq -e '
    def user_filter($table): [.args.metadata.sources[0].tables[] |
      select(.table.name==$table) | .select_permissions[]? |
      select(.role=="user") | .permission.filter];
    user_filter("user")==[{hidden_for_viewer:{_eq:false}}] and
    user_filter("beacon")==[{can_read_content:{_eq:true}}] and
    user_filter("invitation")==[{user_id:{_eq:"X-Hasura-User-Id"}}] and
    (user_filter("inbox_item") | length==1 and
      (.[0]._and | index({user_id:{_eq:"X-Hasura-User-Id"}})!=null))' metadata.json >/dev/null
  local -a post=(curl -q --noproxy '*' -fsS --max-time 30 -H "X-Hasura-Admin-Secret: $secret" -H 'Content-Type: application/json')
  "${post[@]}" "$url/v1/metadata" --data-binary @metadata.json >result
  jq -e '.is_consistent == true' result >/dev/null
  # Query role schemas, not the admin's. Check all operation roots including
  # aggregates, subscriptions and by-pk variants without reading any row.
  for role in user anon; do
    "${post[@]}" "$url/v1/graphql" -H "X-Hasura-Role: $role" -H 'X-Hasura-User-Id: Uv05probe' \
      -d '{"query":"{__schema{queryType{fields{name}} mutationType{fields{name}} subscriptionType{fields{name}}}}"}' >roots
    jq -e --arg role "$role" '
      (.errors == null) and (.data.__schema.queryType.fields | length > 0) and
      ([.data.__schema[] | .fields[]?.name] |
        (if $role=="user" then index("user") != null else index("user") == null end) and
        all(test("statement|search_index|field_content_lexical|account_credential|account_session|account_verified_contact|user_contact|p2p_message|person_note|person_tag|beacon_room_message|fcm_token|capability";"i")|not))' roots >/dev/null
  done
  docker rm -f "$hasura" >/dev/null
  hasura=''
  echo 'metadata consistent; user/anon: no private table roots'
}

# No jobs, API server or subscriptions are started against either copy.
create "$upgrade" tentura_devcopy
counts "$upgrade" >before
head_before=$(sql "$upgrade" -c 'SELECT max(version) FROM schema_version')
echo "paused: isolated copy, source schema=$head_before"
[[ $(sql "$upgrade" -c 'SELECT count(*) FROM public."user"') -gt 0 ]]
pg pg_dump -U postgres -Fc "$upgrade" >backup
sha256sum backup >digest
pg pg_restore -l <backup | grep '^;     dbname:' >identity
grep -Fxq ";     dbname: $upgrade" identity
cat digest

# Roll back to a third, empty database, not on top of the new schema.
create "$restore" template0
sha256sum -c digest
pg pg_restore --single-transaction -U postgres -d "$restore" <backup 2>restore.log || {
  echo 'Restore failed' >&2
  exit 1
}
counts "$restore" >restored
cmp before restored
[[ $(sql "$restore" -c 'SELECT max(version) FROM schema_version') == "$head_before" ]]
echo 'pre-reopen restore verified; no live writes or reopen'

# Read just the row permissions, never connection settings or event secrets.
sql "$upgrade" >previous-filters <<'SQL'
SELECT jsonb_agg(jsonb_build_object('table', t->'table', 'role', p->'role',
                                    'permission', p->'permission'))
FROM hdb_catalog.hdb_metadata,
     jsonb_array_elements(metadata::jsonb#>'{sources,0,tables}') t,
     jsonb_array_elements(t->'select_permissions') p;
SQL
access "$upgrade" false >before-access
[[ -s before-access ]]
grep -q '^profile|' before-access
grep -q '^content|' before-access
create "$clean" template0
sql "$clean" -c 'CREATE EXTENSION pgmer2'
stage "$clean" migrate
stage "$upgrade" migrate
metadata
# No model mount on copied data. Backfill lexical rows only; vector search
# and the write smoke tests use synthetic users in the companion PG suite.
stage "$clean" backfill
stage "$upgrade" backfill
echo 'm0427: retained trust configuration matches exactly'
counts "$upgrade" >after
# Report every delta, even when one table fails. Apart from the verified m0427 key, only the exact X07 set
# may disappear. Reductions in other tables require investigation.
failed=0
LC_ALL=C join -t '|' -a1 -a2 -e - -o '0,1.2,2.2' before after >comparison
awk -F'|' '
  { print }
  $2=="-" || $1=="trust_config" {next}
  $1~/^(capability_evidence_edge|capability_evidence_generation|capability_routing_mute|ego_witness_window|beacon_closure_acknowledgement|phantom_capability_label|person_capability_event)$/ {if ($3!="-") bad=1; next}
  $3=="-" || $3+0<$2+0 {bad=1}
  END {exit bad}' comparison || failed=1
for db in "$clean" "$upgrade"; do
  [[ $(sql "$db" <<'SQL'
SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND (
  (table_name='beacon' AND column_name IN ('primary_need_slug', 'needs')) OR
  (table_name='beacon_help_offer' AND column_name='help_type') OR
  table_name IN ('capability_evidence_edge', 'capability_evidence_generation',
    'capability_routing_mute', 'ego_witness_window', 'beacon_closure_acknowledgement',
    'phantom_capability_label', 'person_capability_event'))
SQL
  ) == 0 ]] || failed=1
  [[ $(sql "$db" -c 'SELECT (SELECT count(*) FROM attributed_statement)+(SELECT count(*) FROM statement_revision)+(SELECT count(*) FROM statement_lexical)+(SELECT count(*) FROM search_index_vector WHERE source_type=$$statement$$)') == 0 ]] || failed=1
done
if (( !failed )); then echo "counts verified; clean and upgraded: X07 objects absent, zero converted statements"; fi

access "$upgrade" true >after-access
added=$(LC_ALL=C comm -13 before-access after-access | wc -l)
for kind in content profile; do
  echo "$kind pairs: $(grep -c "^$kind|" before-access) -> $(grep -c "^$kind|" after-access)"
done
echo "visible pairs: $(wc -l <before-access) -> $(wc -l <after-access), newly visible=$added"
cmp -s before-access after-access || failed=1

exit "$failed"
