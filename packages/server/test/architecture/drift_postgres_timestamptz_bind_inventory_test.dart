@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

/// Guards against Drift/`drift_postgres` binding a plain [DateTime] as bigint
/// epoch millis when comparing to Postgres `timestamptz` columns.
///
/// That mismatch yields:
///   `operator does not exist: timestamp with time zone < bigint`
/// and was the root cause of `beaconClose` failing inside
/// the removed attention-expiry sweep.
///
/// Allowed binds for timestamptz parameters:
/// - `Variable(PgDateTime(...), PgTypes.timestampWithTimezone)`
///   directly or through a typed helper in the same file
/// - `Variable(TypedValue(Type.timestampTz, ...))`
/// - ISO-8601 `Variable<String>(...)` **only when** the SQL casts `$N::timestamptz`
/// - SQL `now()` with no bind
void main() {
  final repoRoot = Directory('lib/data/repository');
  assert(repoRoot.existsSync(), 'run from packages/server');

  final dartFiles =
      repoRoot
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('forbids Variable<DateTime> in data repositories', () {
    final hits = <String>[];
    for (final file in dartFiles) {
      final text = file.readAsStringSync();
      for (final match in RegExp(
        r'Variable\s*<\s*DateTime\s*>',
      ).allMatches(text)) {
        final line = _lineNumber(text, match.start);
        hits.add('${file.path}:$line');
      }
    }
    expect(
      hits,
      isEmpty,
      reason:
          'Use Variable(PgDateTime(now), PgTypes.timestampWithTimezone) or '
          'ISO string + \$N::timestamptz — not Variable<DateTime> (binds as bigint). '
          'Hits: $hits',
    );
  });

  test(
    'bare \$N vs timestamptz columns use PgDateTime or Type.timestampTz',
    () {
      // Column names that are timestamptz in Tentura schema and appear in
      // custom SQL compares/assigns. Keep narrow to avoid false positives.
      final columnOps = RegExp(
        r'\b('
        r'closes_at|opened_at|created_at|updated_at|expires_at|'
        r'available_at|lease_until|muted_until|emailed_at|seen_at|'
        r'last_seen_at|delivered_at|dead_lettered_at|snooze_until|'
        r'descendant_user_created_at|verified_at|revoked_at'
        r')\b'
        r'\s*(?:<|>|<=|>=|=)\s*'
        r'\$(\d+)\b'
        r'(?!\s*::)',
        caseSensitive: false,
      );

      final hits = <String>[];
      for (final file in dartFiles) {
        final text = file.readAsStringSync();
        for (final match in columnOps.allMatches(text)) {
          final param = match.group(2)!;
          final line = _lineNumber(text, match.start);
          // SQL already cast on the same line (e.g. `$1::timestamptz`) — skip.
          // Our regex uses negative lookahead for `::` immediately after $N;
          // also accept `$2::text::timestamptz` style via the lookahead.
          final windowStart = match.start;
          final windowEnd = (match.end + 400).clamp(0, text.length);
          final nearby = text.substring(windowStart, windowEnd);
          if (!_hasSafeTypedBind(text, nearby)) {
            hits.add(
              '${file.path}:$line (column ${match.group(1)} vs \$$param '
              'without ::timestamptz cast or typed Variable nearby)',
            );
          }
        }
      }
      expect(
        hits,
        isEmpty,
        reason:
            'Bare \$N compared to timestamptz needs a typed Drift Variable '
            '(PgDateTime / Type.timestampTz) or an explicit \$N::timestamptz '
            'cast with an ISO string. Hits: $hits',
      );
    },
  );

  test('recognizes a typed helper called in the variables list', () {
    const nearby = r"""
expires_at > $6
''',
      variables: [Variable.withString(path), _bindTimestamp(now)],
    );
""";
    const helper = '''
static Variable<PgDateTime> _bindTimestamp(DateTime date) =>
    Variable(PgDateTime(date), PgTypes.timestampWithTimezone);
''';
    expect(_hasSafeTypedBind('$nearby\n$helper', nearby), isTrue);
    expect(_hasSafeTypedBind(nearby, nearby), isFalse);
    final untypedHelper = helper.replaceFirst(
      'PgTypes.timestampWithTimezone',
      'otherType',
    );
    expect(_hasSafeTypedBind('$nearby\n$untypedHelper', nearby), isFalse);

    final otherBind = nearby.replaceFirst(
      '_bindTimestamp(now)',
      'Variable(now)',
    );
    expect(_hasSafeTypedBind('$otherBind\n$helper', otherBind), isFalse);
    final laterCall = '$otherBind\n$nearby';
    expect(_hasSafeTypedBind('$laterCall\n$helper', laterCall), isFalse);
  });
}

bool _hasSafeTypedBind(String source, String nearby) {
  if (nearby.contains('PgDateTime') ||
      nearby.contains('Type.timestampTz') ||
      nearby.contains('PgTypes.timestampWithTimezone')) {
    return true;
  }

  // Follow helper calls in this statement's variables list. The declaration
  // can be outside the SQL window, but must return an explicit timestamp bind.
  final statement = nearby.split(';').first;
  final variables = RegExp(
    r'\bvariables\s*:\s*\[([^\]]*)\]',
  ).firstMatch(statement)?.group(1);
  if (variables == null) return false;

  final helpers = RegExp(
    r'\bVariable\s*<\s*PgDateTime\s*>\s+(\w+)\s*\([^)]*\)'
    r'\s*=>\s*Variable\s*\([^;]*,\s*PgTypes\.timestampWithTimezone\s*,?\s*\)',
  ).allMatches(source).map((match) => match.group(1)).toSet();
  return RegExp(
    r'(?:^|,)\s*(\w+)\s*\(',
  ).allMatches(variables).any((call) => helpers.contains(call.group(1)));
}

int _lineNumber(String text, int offset) {
  var line = 1;
  for (var i = 0; i < offset && i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0a) line++;
  }
  return line;
}
