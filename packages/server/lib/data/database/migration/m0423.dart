part of '_migrations.dart';

/// Raises the Post write guard's `post_archived` for writes its triggers do not
/// see, such as taking a poll vote back. The lock also holds off a close that
/// does not take the row FOR UPDATE.
final m0423 = Migration('0423', [
  r'''
CREATE FUNCTION public.beacon_post_require_write(p_beacon text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF NOT public.beacon_post_write_allowed(p_beacon, 'no_key_update') THEN
    RAISE EXCEPTION 'post_archived' USING ERRCODE = 'check_violation';
  END IF;
END;
$$
''',
]);
