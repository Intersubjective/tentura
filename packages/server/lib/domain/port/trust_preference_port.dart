/// A user's stored trust preferences (m0216). Only "quiet automatically",
/// stored under its noisy-wall names; it affects no trust weight (m0426).
abstract interface class TrustPreferencePort {
  /// The saved choice of [userId]; off when they never saved one.
  Future<bool> noisyWallEnabled(String userId);

  /// Stores [userId]'s explicit choice. Returns the effective value. Switching
  /// it on also says yes to every pending `QuietOffer` (m0431), or fails whole.
  Future<bool> setNoisyWallEnabled({
    required String userId,
    required bool enabled,
  });
}
