part of '_migrations.dart';

/// Keep confirmation expiry with the operation across handler restarts.
final m0372 = Migration('0372', [
  'ALTER TABLE public.agent_operation ADD COLUMN expires_at timestamptz',
]);
