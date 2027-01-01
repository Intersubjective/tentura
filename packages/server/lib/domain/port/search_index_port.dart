import 'dart:typed_data';

typedef StatementPassage = ({Float32List vector, double mean});

/// One revision of a source, leased to this server.
typedef SearchIndexJob = ({
  String sourceType,
  String sourceId,
  String sourceRevision,

  /// Null when the source has changed since; its job is then about to go.
  String? passage,
});

/// The durable indexing work for this release's model. Every write about a
/// job does nothing once the lease has passed to somebody else.
abstract interface class SearchIndexPort {
  /// Lets sources of this model queue work. Safe to repeat.
  Future<void> stage();

  /// Repairs some sources that changed while nobody recorded work, and returns
  /// whether that was the last of them.
  Future<bool> backfill();

  /// Makes the model's index the one in use once it is complete.
  Future<bool> activate();

  Future<SearchIndexJob?> claim();

  /// Records that the native call for [job] is about to begin. If the process
  /// dies before the job is finished, [job] is quarantined. False when the
  /// lease is lost.
  Future<bool> begin(SearchIndexJob job);

  /// Returns whether the vector was stored.
  Future<bool> store(
    SearchIndexJob job,
    Float32List vector,
    double? mean, {
    List<StatementPassage> passages = const [],
  });

  /// Counts an attempt: [job] waits longer after each, and is quarantined
  /// after the last.
  Future<void> fail(SearchIndexJob job);

  /// Gives [job] back unattempted.
  Future<void> release(SearchIndexJob job);
}
