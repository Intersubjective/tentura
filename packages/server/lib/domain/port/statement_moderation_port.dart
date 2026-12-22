/// Evidence is independent of the source's lifetime and never includes the
/// identities of either account.
final class StatementEvidence {
  const StatementEvidence({
    required this.revisionId,
    required this.kind,
    required this.text,
    required this.createdAt,
  });

  final String revisionId;
  final String kind;
  final String text;
  final DateTime createdAt;
}

abstract interface class StatementModerationPort {
  Future<String> saveCopy({required String revisionId, required String kind});
  Future<StatementEvidence?> readCopy(String copyId);
  Future<void> deleteExpired(DateTime now);
}
