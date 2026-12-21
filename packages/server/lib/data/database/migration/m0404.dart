part of '_migrations.dart';

/// Each claim of an onboarding run takes the next lease fence, so a call
/// whose lease another call took over cannot write to the run.
final m0404 = Migration('0404', [
  '''
ALTER TABLE public.agent_onboarding_run
  ADD COLUMN lease_fence bigint NOT NULL DEFAULT 0 CHECK (lease_fence >= 0)
''',
]);
