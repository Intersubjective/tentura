part of '_migrations.dart';

/// Protect private tag undo snapshots with the existing owner-scope guard.
final m0387 = Migration('0387', [
  '''
CREATE TRIGGER assert_owner_scope
BEFORE INSERT OR UPDATE ON public.person_tag_apply_undo
FOR EACH ROW EXECUTE FUNCTION public.assert_owner_scope('owner_id')
''',
]);
