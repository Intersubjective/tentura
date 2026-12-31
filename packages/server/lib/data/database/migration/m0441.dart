part of '_migrations.dart';

/// One private opt-in per Request, including direct closures without an epoch.
/// Absence means unconfirmed; publication follows the Request's own status.
final m0441 = Migration('0441', [
  '''
CREATE TABLE public.beacon_closure_success (
  beacon_id text PRIMARY KEY REFERENCES public.beacon(id) ON DELETE CASCADE
)
''',
]);
