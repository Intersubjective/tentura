part of '_migrations.dart';

/// Expose the existing active Request bond on Hasura profile reads.
final m0364 = Migration('0364', [
  r'''
CREATE FUNCTION public.user_get_shares_active_context(
  user_row public."user",
  hasura_session json
) RETURNS boolean
LANGUAGE sql STABLE
AS $$
  SELECT public.person_bond(hasura_session ->> 'x-hasura-user-id', user_row.id)
$$
''',
]);
