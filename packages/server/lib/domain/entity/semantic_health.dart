/// What the operator needs to know about indexing and native crashes. Never
/// names a source.
typedef SemanticHealth = ({
  bool safeMode,

  /// Unfinished work that may still be attempted.
  int queuedJobs,
  int quarantinedRevisions,

  /// The crashes that count towards safe mode now.
  int recentCrashes,
});
