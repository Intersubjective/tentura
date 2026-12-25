part of '_migrations.dart';

/// The server-wide default of the noisy-contact switch goes away: only a
/// user's saved choice counts, and no row means off. Kind 7 and its evidence
/// stay; wall levels, which only that kind had, are no longer read (m0425).
final m0426 = Migration('0426', [
  "DELETE FROM public.trust_config WHERE key = 'noisy_wall_enabled'",
  'ALTER TABLE public.trust_kind_config DROP COLUMN wall_levels',
]);
