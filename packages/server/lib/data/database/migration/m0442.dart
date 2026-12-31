part of '_migrations.dart';

/// One private opt-in per Request, including direct closures without an epoch.
/// Absence means unconfirmed; publication follows the Request's own status.
final m0442 = Migration('0442', [
  '''
CREATE TABLE public.beacon_closure_success (
  beacon_id text PRIMARY KEY REFERENCES public.beacon(id) ON DELETE CASCADE
)
''',
]);
