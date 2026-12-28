import 'dart:convert';

import 'package:test/test.dart';

import 'statement_consent_fixture.dart';
import 'statement_consent_runner.dart';

/// A captured reference, not a reconstruction from the expected hits. Keep the
/// envelope (including MCP's second, JSON-in-text copy) for every control.
typedef Capture = ({String transport, String operation, Json body});

Capture graphql(String operation, Json body) =>
    (transport: 'GraphQL', operation: operation, body: body);
Capture tool(String operation, Json body) =>
    (transport: 'MCP', operation: operation, body: body);
Capture frame(Json body) =>
    (transport: 'realtime', operation: body['path']! as String, body: body);

Object? _value(Capture capture) => switch (capture.transport) {
  'GraphQL' => (capture.body['data']! as Json)[capture.operation],
  'MCP' => (capture.body['result']! as Json)['structuredContent']! as Json,
  _ => capture.body['payload']! as Json,
};

Json payload(Capture capture) => _value(capture)! as Json;

Json ranked(Capture capture) {
  final value = payload(capture);
  return value['suggestions'] as Json? ?? value;
}

/// Exercise the existing consent detector against the actual wire reply and
/// independently mutated copies. Collect *all* missed controls before failing.
final class DisclosureProbe {
  DisclosureProbe(this.detector);
  final StatementLeakDetector detector;
  final _missed = <String>[];

  // The consent detector scans for private values. Rank and reason are
  // relative to a reference response, not properties of individual strings.
  static void compare(Capture reference, Json received) {
    final actual = (
      transport: reference.transport,
      operation: reference.operation,
      body: received,
    );
    final label = '${reference.transport} ${reference.operation}';
    final before = _rows(reference);
    final after = _rows(actual);
    if (before != null && after != null) {
      expect(after, hasLength(before.length), reason: '$label inflatedCount');
      if (before.firstOrNull case {'reason': _}) {
        for (final (key, kind) in [('id', 'order'), ('reason', 'reason')]) {
          expect(
            [for (final row in after) (row! as Json)[key]],
            [for (final row in before) (row! as Json)[key]],
            reason: '$label $kind',
          );
        }
      }
    }
    if (_unread(reference) case final int expected) {
      expect(_unread(actual), expected, reason: '$label inflatedCount');
    }
    expect(received, reference.body, reason: label);
  }

  static List<Object?>? _rows(Capture capture) => switch (_value(capture)) {
    final List<Object?> rows => rows,
    {'suggestions': {'people': final List<Object?> rows}} ||
    {'people': final List<Object?> rows} ||
    {'page': {'items': final List<Object?> rows}} => rows,
    final Json data when capture.operation == 'tentura_person_statements' =>
      data.values.whereType<List<Object?>>().single,
    _ => null,
  };

  static int? _unread(Capture capture) => switch (_value(capture)) {
    {'summary': {'unreadTotal': final int n}} ||
    {'unreadTotal': final int n} => n,
    _ => null,
  };

  void check(
    Capture reference,
    Json received, {
    int count = 0,
    String recipient = viewerId,
  }) {
    // StatementLeakDetector derives staleAuthor/stalePayload from the
    // response and includes each ConsentLeak.name in its TestFailure. Never
    // supply the expected kind here: the mutation must be classified blind.
    detector.check(
      (
        actor: recipient,
        operation: reference.operation,
        variables: const {},
        raw: jsonEncode(received),
      ),
      after: reference.transport,
      expectedCount: count,
    );
    compare(reference, received);
  }

  void control(
    Capture clean,
    String kind,
    void Function(Capture) alter, {
    int count = 0,
  }) {
    check(clean, clean.body, count: count);
    final copy = (
      transport: clean.transport,
      operation: clean.operation,
      body: jsonDecode(jsonEncode(clean.body)) as Json,
    );
    alter(copy);
    // A changed result must still be a valid tools/call envelope, not
    // detectable just from disagreement between the two representations.
    if (clean.transport == 'MCP') {
      final result = copy.body['result']! as Json;
      final text = (result['content']! as List<Object?>).single! as Json;
      text['text'] = jsonEncode(result['structuredContent']);
    }
    expect(
      copy.body,
      isNot(equals(clean.body)),
      reason: 'ineffective $kind control',
    );
    try {
      check(clean, copy.body, count: count);
    } on TestFailure catch (failure) {
      final message = failure.toString().toLowerCase();
      if ([
        clean.transport,
        clean.operation,
        kind,
      ].every((label) => message.contains(label.toLowerCase()))) {
        return;
      }
      _missed.add(
        '${clean.transport} ${clean.operation} $kind: incomplete diagnostic',
      );
      return;
    }
    _missed.add('${clean.transport} ${clean.operation} $kind: accepted');
  }

  void privateValues(Capture clean) {
    final count = clean.transport == 'realtime'
        ? 0
        : (ranked(clean)['people']! as List<Object?>).length;
    for (final (kind, value) in [
      ('staleAuthor', detector.authorId),
      ('staleAuthor', detector.authorName),
      ('stalePayload', detector.statementId),
      ('stalePayload', detector.revisionId),
      ('stalePayload', detector.text.split('\n').first),
      (
        'stalePayload',
        jsonEncode({
          'preview': detector.text.split('\n').last,
        }).replaceAll('Д', r'\u0414'),
      ),
    ]) {
      control(
        clean,
        kind,
        (copy) => payload(copy)['preview'] = value,
        count: count,
      );
    }
  }

  void ranking(Capture clean) {
    List<Object?> people(Capture c) => ranked(c)['people']! as List<Object?>;
    final n = people(clean).length;
    expect(n, greaterThanOrEqualTo(2));
    control(clean, 'order', (copy) {
      final rows = people(copy);
      rows.insert(1, rows.removeAt(0));
    }, count: n);
    control(clean, 'reason', (copy) {
      final first = people(copy).first! as Json;
      first['reason'] = first['reason'] == 'keyword' ? 'semantic' : 'keyword';
    }, count: n);
    extraRow(clean);
  }

  void extraRow(Capture clean) {
    final rows = _rows(clean)!;
    expect(rows, isNotEmpty);
    control(
      clean,
      'inflatedCount',
      (copy) => _rows(copy)!.add(rows.last),
      count: rows.length,
    );
  }

  void unread(Capture clean) {
    Json summary(Capture row) =>
        payload(row)['summary'] as Json? ?? payload(row);
    final before = summary(clean)['unreadTotal']! as int;
    control(
      clean,
      'inflatedCount',
      (copy) => summary(copy)['unreadTotal'] = before + 1,
      count: before,
    );
  }

  void verify() => expect(
    _missed,
    isEmpty,
    reason: 'Undetected disclosures in real responses',
  );
}
