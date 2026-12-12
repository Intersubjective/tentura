typedef ContactCheckAnswer = ({bool alreadyOnTentura, bool reachedDailyLimit});
typedef ContactCheckBatch = ({
  Map<String, bool> answers,
  bool reachedDailyLimit,
});

abstract interface class EmailDiscoverabilityPort {
  /// Reads the account's setting. Accounts that have never set it read ON.
  Future<bool> getForAccount(String userId);

  /// Persists an explicit choice and returns the stored value.
  Future<bool> setForAccount({required String userId, required bool enabled});

  /// Charges one check for a match or miss. Returns null at the daily limit.
  /// Joins the import transaction and reads its owner's batch cache when
  /// [useCache] is set.
  Future<ContactCheckAnswer?> checkEmail(
    String callerId,
    String normalizedEmail, {
    bool useCache = false,
  });

  /// Answers as many distinct normalized emails as the cache and quota allow.
  Future<ContactCheckBatch> checkEmailsBatch(
    String callerId,
    Set<String> normalizedEmails,
  );

  /// Revalidates a saved import match without charging another check.
  Future<bool> hasVisibleEmailMatch(
    String callerId,
    List<String> normalizedEmails,
  );
}
