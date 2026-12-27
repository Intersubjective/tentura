part of '_migrations.dart';

/// Brings back the two-argument `contact_record_cant_help` that m0431 dropped.
///
/// The previous release calls it while it serves traffic during a deploy and
/// after a rollback. It does not say whether the call is an answer or leaving
/// a Post, so, as for the rows from before m0431, no answer is recorded.
final m0433 = Migration('0433', [
  r'''
CREATE FUNCTION public.contact_record_cant_help(p_beacon text, p_user text)
RETURNS boolean
    LANGUAGE sql
    AS $$
  SELECT public.contact_record_cant_help(p_beacon, p_user, false)
$$
''',
]);
