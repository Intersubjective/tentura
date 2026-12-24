import 'dart:convert';

import 'package:test/test.dart';

/// What one person got back from one operation. `raw` is the untouched
/// response body, so nothing a mapper would drop can escape the detector.
/// Any transport can produce it.
typedef ConsentExchange = ({
  String actor,
  String operation,
  Map<String, Object?> variables,
  String raw,
});

/// One named change, with the people who must not learn of the statement
/// once it is done. [apply] makes the change and checks its own outcome.
final class ConsentTransition {
  const ConsentTransition(
    this.name,
    this.apply, {
    required this.hiddenFrom,
  });

  final String name;
  final Future<void> Function() apply;
  final Set<String> hiddenFrom;
}

/// The counts each person was given after a step, by person and operation:
/// the length of a list, or the unread total of an Activity operation. An
/// operation that returns a single statement has no entry.
typedef ConsentStepResult = ({
  String name,
  Map<String, Map<String, int>> counts,
});

/// The kinds of leak. A failure names each kind it found by its enum name.
enum ConsentLeak {
  /// The author's ID or display name.
  staleAuthor,

  /// More rows or a higher unread total than the person may have.
  inflatedCount,

  /// The words of the statement, or its statement or revision ID.
  stalePayload,
}

/// Finds traces of a statement in a response to someone who must not see it.
final class StatementLeakDetector {
  const StatementLeakDetector({
    required this.authorId,
    required this.authorName,
    required this.text,
    required this.statementId,
    required this.revisionId,
  });

  final String authorId;
  final String authorName;
  final String text;
  final String statementId;
  final String revisionId;

  /// Throws a `TestFailure` that names the operation and every
  /// [ConsentLeak] in [exchange]. [expectedCount] is the highest number of
  /// rows, and the highest unread total, that the person may be given.
  ///
  /// An error may repeat an ID that the caller sent. Response data may not.
  /// The failure also names the step [after] which the response was read.
  void check(
    ConsentExchange exchange, {
    int expectedCount = 0,
    String? after,
  }) {
    final body = jsonDecode(exchange.raw) as Map<String, Object?>;
    final refused = _strings(body.remove('errors')).toList();
    final returned = _strings(body).toList();
    bool has(String secret) =>
        [...returned, ...refused].any((value) => value.contains(secret));
    bool hasId(String id) =>
        returned.any((value) => value.contains(id)) ||
        !exchange.variables.containsValue(id) && has(id);

    final (:rows, :unread) = _count(exchange);
    final leaks = [
      if (hasId(authorId) || has(authorName)) ConsentLeak.staleAuthor,
      if ((rows ?? 0) > expectedCount || (unread ?? 0) > expectedCount)
        ConsentLeak.inflatedCount,
      if (hasId(statementId) || hasId(revisionId) || _lines.any(has))
        ConsentLeak.stalePayload,
    ];
    if (leaks.isEmpty) return;
    fail(
      '${after == null ? '' : 'After "$after": '}'
      '${exchange.operation} leaked ${leaks.map((leak) => leak.name).join(', ')}'
      ' to ${exchange.actor}',
    );
  }

  /// One line of [text] is a leak too, as in a preview.
  Iterable<String> get _lines =>
      text.split('\n').map((line) => line.trim()).where((l) => l.isNotEmpty);
}

/// Every key and string in decoded JSON. Some fields carry JSON of their own
/// as a string, whose escapes would hide a secret, so those are decoded too.
Iterable<String> _strings(Object? json) sync* {
  switch (json) {
    case final Map<String, Object?> object:
      yield* object.keys;
      yield* object.values.expand(_strings);
    case final List<Object?> list:
      yield* list.expand(_strings);
    case final String value:
      yield value;
      if (value.startsWith(RegExp(r'\s*[\[{"]'))) {
        try {
          yield* _strings(jsonDecode(value));
        } on FormatException {
          // Ordinary text that only starts like JSON.
        }
      }
  }
}

/// The rows and the unread total in a response, each null where the
/// operation returned none.
({int? rows, int? unread}) _count(ConsentExchange exchange) {
  final body = jsonDecode(exchange.raw) as Map<String, Object?>;
  final data = body['data'] as Map<String, Object?>?;
  return switch (data?[exchange.operation]) {
    final List<Object?> list => (rows: list.length, unread: null),
    {
      'summary': {'unreadTotal': final int unread},
      'page': {'items': final List<Object?> items},
    } =>
      (rows: items.length, unread: unread),
    {'unreadTotal': final int unread} => (rows: null, unread: unread),
    _ => (rows: null, unread: null),
  };
}

/// Applies transitions in order and looks for leaks after each of them.
final class ConsentTransitionRunner {
  const ConsentTransitionRunner({
    required this.actors,
    required this.readAll,
    required this.detector,
  });

  final List<String> actors;

  /// Everything one person can read now, through the transport under test.
  final Future<List<ConsentExchange>> Function(String actor) readAll;

  /// Built after a step, as the first step creates the protected IDs.
  final StatementLeakDetector Function() detector;

  /// After every step, reads as every actor and checks all responses to the
  /// people the step hides the statement from. The first leak stops the run
  /// with a `TestFailure` that names the step as well.
  Future<List<ConsentStepResult>> run(List<ConsentTransition> steps) async {
    final results = <ConsentStepResult>[];
    for (final step in steps) {
      await step.apply();
      final counts = <String, Map<String, int>>{};
      for (final actor in actors) {
        final replies = await readAll(actor);
        if (step.hiddenFrom.contains(actor)) {
          for (final reply in replies) {
            detector().check(reply, after: step.name);
          }
        }
        counts[actor] = {
          for (final reply in replies)
            if (_count(reply) case (:final rows, :final unread))
              reply.operation: ?(unread ?? rows),
        };
      }
      results.add((name: step.name, counts: counts));
    }
    return results;
  }
}
