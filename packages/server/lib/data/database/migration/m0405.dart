part of '_migrations.dart';

/// Keep the viewer's bulk rating scan independent of the outer user row.
/// PostgreSQL can inline this computed field into Hasura's lateral join and
/// reuse the scan for every user, varying only the destination filter.
final m0405 = Migration('0405', [
  r'''
CREATE OR REPLACE FUNCTION public.user_get_scores(user_row public."user", hasura_session json)
RETURNS SETOF public.mutual_score
LANGUAGE sql STABLE
AS $$
SELECT r.*
FROM public.rating(coalesce(hasura_session ->> 'x-hasura-query-context', ''), hasura_session) r
WHERE r.dst = user_row.id
$$
''',
]);
