@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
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
      final hits = [
        for (final file in dartFiles)
          ..._bareTimestampBindHits(file.readAsStringSync(), file.path),
      ];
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
    const query = r"""
    database.customSelect(
      r'SELECT id FROM sample WHERE path = $1 AND expires_at > $2',
      variables: [Variable.withString(path), _bindTimestamp(now)],
    );
""";
    const helper = '''
static Variable<PgDateTime> _bindTimestamp(DateTime date) =>
    Variable(PgDateTime(date), PgTypes.timestampWithTimezone);
''';
    List<String> hits(String body, [String declaration = helper]) =>
        _bareTimestampBindHits(
          'class Sample { void read() { $body } $declaration }',
          'fixture.dart',
        );
    expect(hits(query), isEmpty);
    expect(hits(query, ''), hasLength(1));
    final untypedHelper = helper.replaceFirst(
      'PgTypes.timestampWithTimezone',
      'otherType',
    );
    expect(hits(query, untypedHelper), hasLength(1));

    final otherBind = query.replaceFirst(
      '_bindTimestamp(now)',
      'Variable(now)',
    );
    expect(hits(otherBind), hasLength(1));
    expect(hits('$otherBind\n$query'), hasLength(1));
  });

  const timestampColumns = [
    'closes_at',
    'opened_at',
    'created_at',
    'updated_at',
    'expires_at',
    'available_at',
    'lease_until',
    'muted_until',
    'emailed_at',
    'seen_at',
    'last_seen_at',
    'delivered_at',
    'dead_lettered_at',
    'snooze_until',
    'descendant_user_created_at',
    'verified_at',
    'revoked_at',
  ];
  for (final column in timestampColumns) {
    test(
      'detects an untyped timestamptz bind for $column across a long SQL predicate',
      () {
        const bare = r'$1';
        const isoString = 'Variable.withString(cutoff.toIso8601String())';
        final comments = List.filled(16, '-- Compare against the cutoff time.');

        String source(String placeholder, String bind) =>
            '''
class Sample {
static Variable<PgDateTime> _bindTimestamp(DateTime date) =>
    Variable(PgDateTime(date), PgTypes.timestampWithTimezone);

void read() {
database.customSelect(
  r"""
SELECT $column FROM (SELECT clock_timestamp() AS $column) AS sample
WHERE $column > $placeholder
${comments.join('\n')}
AND \$2 <= clock_timestamp()
""",
  variables: [
    $bind,
    _bindTimestamp(now),
  ],
);
}
}
''';
        expect(
          _bareTimestampBindHits(source(bare, isoString), 'fixture.dart'),
          [contains('column $column vs $bare ')],
        );
        for (final cast in ['::timestamptz', '::text::timestamptz']) {
          expect(
            _bareTimestampBindHits(
              source('$bare$cast', isoString),
              'fixture.dart',
            ),
            isEmpty,
            reason:
                'An ISO string is valid when the SQL explicitly casts $bare$cast.',
          );
        }
        expect(
          _bareTimestampBindHits(
            source(bare, '_bindTimestamp(cutoff)'),
            'fixture.dart',
          ),
          isEmpty,
        );
      },
    );
  }

  test('checks the bind for the matching timestamptz placeholder', () {
    final file = File('lib/data/repository/agent_operation_repository.dart');
    final source = file.readAsStringSync();
    const predicate = r'expires_at > $6';
    expect(source, contains(predicate));
    expect(_bareTimestampBindHits(source, file.path), isEmpty);

    // _acquire prepends the three key binds. The new comparison uses $7,
    // leaving expires_at compared to the untyped sixth bind.
    final withSecondComparison = source.replaceFirst(
      predicate,
      '$predicate\n'
      r'AND $7 <= clock_timestamp()',
    );
    final untypedSource = withSecondComparison.replaceFirst(
      '_timestamp(now),',
      'Variable(now),\n        _timestamp(now),',
      withSecondComparison.indexOf(predicate),
    );
    expect(untypedSource, isNot(withSecondComparison));

    expect(
      _bareTimestampBindHits(untypedSource, file.path),
      [contains(r'column expires_at vs $6 ')],
    );
  });
}

List<String> _bareTimestampBindHits(String text, String path) {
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

  final matches = columnOps.allMatches(text).toList();
  if (matches.isEmpty) return [];

  final calls = _BindCalls();
  parseString(content: text, path: path).unit.accept(calls);
  final helpers = RegExp(
    r'\bVariable\s*<\s*PgDateTime\s*>\s+(\w+)\s*\([^)]*\)'
    r'\s*=>\s*Variable\s*\([^;]*,\s*PgTypes\.timestampWithTimezone\s*,?\s*\)',
  ).allMatches(text).map((match) => match.group(1)).toSet();

  final hits = <String>[];
  for (final match in matches) {
    final param = int.parse(match.group(2) ?? '0');
    final line = _lineNumber(text, match.start);
    final bind = calls.bindAt(match.start, param);
    if (!_isTypedTimestampBind(bind, helpers)) {
      hits.add(
        '$path:$line (column ${match.group(1)} vs \$$param '
        'without ::timestamptz cast or typed Variable at that position)',
      );
    }
  }
  return hits;
}

bool _isTypedTimestampBind(Expression? bind, Set<String?> helpers) {
  if (bind is! MethodInvocation) return false;
  if (bind.target == null && helpers.contains(bind.methodName.name)) {
    return true;
  }
  if (bind.methodName.name != 'Variable') return false;

  final arguments = bind.argumentList.arguments;
  return arguments.lastOrNull?.toSource() == 'PgTypes.timestampWithTimezone' ||
      switch (arguments.singleOrNull) {
        final MethodInvocation typed
            when typed.methodName.name == 'TypedValue' =>
          typed.argumentList.arguments.firstOrNull?.toSource() ==
              'Type.timestampTz',
        _ => false,
      };
}

final class _BindCalls extends RecursiveAstVisitor<void> {
  final _calls = <MethodInvocation, ListLiteral>{};

  @override
  void visitMethodInvocation(MethodInvocation node) {
    for (final argument
        in node.argumentList.arguments.whereType<NamedArgument>()) {
      final variables = argument.argumentExpression;
      if (argument.name.lexeme == 'variables' && variables is ListLiteral) {
        _calls[node] = variables;
      }
    }
    super.visitMethodInvocation(node);
  }

  Expression? bindAt(int offset, int param) {
    for (final MapEntry(key: call, value: variables) in _calls.entries) {
      for (final argument in call.argumentList.arguments) {
        final sql = argument is NamedArgument
            ? argument.argumentExpression
            : argument;
        if (sql is! StringLiteral || offset < sql.offset || offset >= sql.end) {
          continue;
        }
        final binds = argument is NamedArgument
            ? _forwardedBinds(call, argument.name.lexeme, variables)
            : _expand(variables);
        if (binds != null && param > 0 && param <= binds.length) {
          return binds[param - 1];
        }
      }
    }
    return null;
  }

  // A wrapper can interpolate a SQL fragment and prepend binds before
  // spreading the caller's variables into the executed statement.
  List<Expression>? _forwardedBinds(
    MethodInvocation call,
    String fragment,
    ListLiteral variables,
  ) {
    final method = _localMethod(call);
    final callerBinds = _expand(variables);
    if (method == null || callerBinds == null) return null;

    for (final MapEntry(key: inner, value: innerVariables) in _calls.entries) {
      if (inner.thisOrAncestorOfType<MethodDeclaration>() != method) continue;
      final sql = inner.argumentList.arguments.firstOrNull;
      if (sql is StringInterpolation &&
          sql.elements.whereType<InterpolationExpression>().any(
            (element) => element.expression.toSource() == fragment,
          )) {
        return _expand(innerVariables, forwarded: callerBinds);
      }
    }
    return null;
  }

  List<Expression>? _expand(
    ListLiteral variables, {
    List<Expression>? forwarded,
  }) {
    final binds = <Expression>[];
    for (final element in variables.elements) {
      switch (element) {
        case Expression():
          binds.add(element);
        case SpreadElement(expression: SimpleIdentifier(name: 'variables'))
            when forwarded != null:
          binds.addAll(forwarded);
        case SpreadElement(expression: final MethodInvocation call):
          final body = _localMethod(call)?.body;
          if (body is! ExpressionFunctionBody) return null;
          final expression = body.expression;
          if (expression is! ListLiteral) return null;
          final prefix = _expand(expression);
          if (prefix == null) return null;
          binds.addAll(prefix);
        default:
          return null;
      }
    }
    return binds;
  }

  MethodDeclaration? _localMethod(MethodInvocation call) => call
      .thisOrAncestorOfType<ClassDeclaration>()
      ?.body
      .members
      .whereType<MethodDeclaration>()
      .where((method) => method.name.lexeme == call.methodName.name)
      .firstOrNull;
}

int _lineNumber(String text, int offset) {
  var line = 1;
  for (var i = 0; i < offset && i < text.length; i++) {
    if (text.codeUnitAt(i) == 0x0a) line++;
  }
  return line;
}
