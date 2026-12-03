part of '_migrations.dart';

/// The cached visible set reads direct votes and published MeritRank scores.
/// A local projection write does not change either input. The publisher
/// advances the MeritRank epoch after sync. Bumping the generation during
/// projection made the trust pair lock conflict with the vote's generation
/// lock when that vote went on to project the same pair.
final m0356 = Migration('0356', [
  'DROP TRIGGER visibility_trust_generation_trust_edge_trg ON public.user_trust_edge',
]);
