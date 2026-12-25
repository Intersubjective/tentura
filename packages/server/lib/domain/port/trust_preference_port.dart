/// A user's stored trust preferences (m0216). Only the noisy-contact switch,
/// which no longer affects trust weights (m0425).
abstract interface class TrustPreferencePort {
  /// The stored noisy-contact switch of [userId]: the user's own choice, else
  /// the server default (`TRUST_NOISY_WALL_ENABLED`).
  Future<bool> noisyWallEnabled(String userId);

  /// Stores [userId]'s explicit choice. Returns the effective value.
  Future<bool> setNoisyWallEnabled({
    required String userId,
    required bool enabled,
  });
}
