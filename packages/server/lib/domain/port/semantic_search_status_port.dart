/// Whether search by meaning can encode a query, apart from server liveness.
enum SemanticSearchState {
  /// Switched off in the settings.
  disabled,

  /// Switched on, but the encoder is still loading (or already stopping).
  unavailable,

  /// The encoder failed to load, ended, or is kept off after repeated crashes;
  /// it stays so until a restart.
  degraded,
  ready,
}

// ignore: one_member_abstracts -- injectable status port, as MeritrankStatusPort
abstract class SemanticSearchStatusPort {
  Future<SemanticSearchState> status();
}
