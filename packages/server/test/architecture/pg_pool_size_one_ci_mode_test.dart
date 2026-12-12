// The functional PG suite must also run with a single pooled connection, so a
// scope that re-enters its own lease hangs or fails deterministically instead
// of passing on a spare connection. Tests that deliberately need several
// connections opt out with the `multi-connection` tag.

@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

const _overrideVar = 'TENTURA_TEST_PG_POOL_SIZE';
const _multiTag = 'multi-connection';

final _repoRoot = Directory('../..').absolute;

/// The pg case branch of the CI job, as logical commands: line continuations
/// joined, comments and blank lines dropped.
List<String> _pgJobCommands() {
  final text = File(
    '${_repoRoot.path}/.github/workflows/pipeline.yml',
  ).readAsStringSync();
  final start = text.indexOf(RegExp(r'^\s*pg\)\s*$', multiLine: true));
  expect(start, isNonNegative, reason: 'pg case branch not found');
  // Up to the next case label, whichever target follows.
  final end = text.indexOf(
    RegExp(r'^\s*[\w-]+\)\s*$', multiLine: true),
    start + 1,
  );
  expect(end, greaterThan(start), reason: 'no case branch after pg');
  final joined = text.substring(start, end).replaceAll(RegExp(r'\\\s*\n'), ' ');
  return [
    for (final line in joined.split('\n'))
      if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.trim(),
  ];
}

List<String> _dartTestCommands() => [
  for (final c in _pgJobCommands())
    if (c.contains('dart test')) c,
];

/// Value of `--[option] value` / `--[option]=value` in [command], unquoted.
String? _optionValue(String command, String option) {
  final match = RegExp(
    '--$option(?:=|\\s+)("[^"]*"|\'[^\']*\'|\\S+)',
  ).firstMatch(command);
  return match?.group(1)?.replaceAll(RegExp('^["\']|["\']\$'), '');
}

Iterable<File> _dartFilesUnderTest() => Directory('test')
    .listSync(recursive: true)
    .whereType<File>()
    .where(
      (f) =>
          f.path.endsWith('.dart') &&
          !f.path.contains('.dart_tool') &&
          !f.path.endsWith('.mocks.dart'),
    );

/// Probes and tests of the override itself read the ambient pool size on
/// purpose.
bool _isPoolOverrideSupport(String path) =>
    path.contains('disposable_pg_target') ||
    path.contains('single_connection_cross_handle_probe');

const _poolSizeNames = 'maxConnectionCount|connections';
const _poolSizeArgument = '(?<![\\w.])(?:$_poolSizeNames):\\s*';

/// True when the source can set a pool size above one. A fixture can forward
/// the caller's optional size if its own default leaves the size unchanged or
/// sets it to one. The test-source scan checks any explicit caller override.
bool _sizesPoolAboveOne(String source, {bool fixture = false}) {
  final sizing = RegExp('$_poolSizeArgument([^,)\\s]+)');
  final parameters = RegExp(
    r'\bint(\?)?\s+('
    '$_poolSizeNames'
    r')\s*(?:=\s*([^,}]+))?[,}]',
  ).allMatches(source);
  final forwardedSize = RegExp(
    '$_poolSizeArgument($_poolSizeNames)'
    r'(?:\s*\?\?\s*testPoolSizeOverride\(\))?\s*[,)]',
  );
  // Recognize a local constant passed directly to the next call. Restrict the
  // match to that statement so a declaration in another scope cannot exempt it.
  final fixedSingleConnectionOffsets = fixture
      ? RegExp(
          r'\bconst\s+(?:int\s+)?([a-zA-Z_]\w*)\s*=\s*1\s*;\s*'
          r'(?:final\s+\w+\s*=\s*|return\s+)?\w+\(\s*'
          '(?=$_poolSizeArgument'
          r'\1\s*[,)])',
        ).allMatches(source).map((match) => match.end).toSet()
      : const <int>{};

  bool forwardsOptionalSize(RegExpMatch use) {
    final name = forwardedSize.matchAsPrefix(source, use.start)?[1];
    if (name == null) return false;
    final declarations = parameters.where((parameter) => parameter[2] == name);
    return declarations.isNotEmpty &&
        declarations.every((parameter) {
          final defaultValue = parameter[3]?.trim();
          return defaultValue == '1' ||
              (parameter[1] == '?' && defaultValue == null);
        });
  }

  // Like a literal maxConnectionCount of 1, this map entry caps the pool.
  final environmentSizing = RegExp(
    r'''POSTGRES_MAXCONN(?!['"]\s*:\s*(?:'1'|"1")\s*[,}])''',
  );
  return sizing.allMatches(source).any((m) {
        return m.group(1) != '1' &&
            !fixedSingleConnectionOffsets.contains(m.start) &&
            !(fixture && forwardsOptionalSize(m));
      }) ||
      source.contains('pgMaxConnectionCount') ||
      environmentSizing.hasMatch(source);
}

final _tagDeclarations = [
  RegExp(r'@Tags\(\[([^\]]*)\]\)'),
  RegExp(r"tags:\s*(?:const\s*)?(\[[^\]]*\]|'[^']*')"),
];

/// File-, group- and test-level `pg` tag declarations lacking
/// `multi-connection`.
List<String> _untaggedPgDeclarations(String path, String source) => [
  for (final pattern in _tagDeclarations)
    for (final m in pattern.allMatches(source))
      if (m.group(1)!.contains("'pg'") && !m.group(1)!.contains("'$_multiTag'"))
        '$path: ${m.group(0)}',
];

void main() {
  group('pool-size-1 CI mode', () {
    test('dart_test.yaml declares the multi-connection tag', () {
      final yaml = File('dart_test.yaml').readAsStringSync();
      expect(yaml, matches(RegExp('^  $_multiTag:', multiLine: true)));
    });

    test('only the private avatar row-lock case requires the normal pool', () {
      final source = File(
        'test/data/database/private_avatar_cleanup_pg_test.dart',
      ).readAsStringSync();
      final fileTags = _tagDeclarations.first.firstMatch(source)?.group(1);
      expect(
        fileTags,
        allOf(contains("'pg'"), isNot(contains("'$_multiTag'"))),
      );
      final normalPoolTests = source
          .split(RegExp(r'^ +test\(', multiLine: true))
          .skip(1)
          .where(
            (registration) => _tagDeclarations.last
                .allMatches(registration)
                .any((tag) => tag[1]?.contains("'$_multiTag'") ?? false),
          );
      expect(normalPoolTests, hasLength(1));
      expect(
        normalPoolTests.single,
        contains("'collects available work while another queue row is locked'"),
      );
    });

    test('one dart test command runs the pg suite with the pool override and '
        'without the multi-connection tests', () {
      final pooled = [
        for (final c in _dartTestCommands())
          if (c.contains('$_overrideVar=1')) c,
      ];
      expect(pooled, hasLength(1), reason: 'exactly one pool-size-1 run');
      final command = pooled.single;
      expect(_optionValue(command, 'tags'), contains('pg'));
      final excluded = _optionValue(command, 'exclude-tags') ?? '';
      expect(excluded, contains(_multiTag));
      expect(excluded, contains('mr'), reason: 'still serial-only elsewhere');
      expect(_optionValue(command, 'tags'), isNot(contains(_multiTag)));
    });

    test('a separate dart test command, without the override, runs the '
        'multi-connection tests with the normal pool', () {
      final normal = [
        for (final c in _dartTestCommands())
          if (!c.contains(_overrideVar) &&
              (_optionValue(c, 'tags') ?? '').contains(_multiTag))
            c,
      ];
      expect(normal, hasLength(1), reason: 'exactly one normal-pool run');
      expect(
        _optionValue(normal.single, 'exclude-tags') ?? '',
        isNot(contains(_multiTag)),
      );
      expect(
        _pgJobCommands().where((c) => c.contains(_overrideVar)),
        hasLength(1),
        reason:
            'the override must be scoped to the pool-size-1 command, '
            'not exported to the normal-pool run',
      );
    });

    test('every pg tag declaration in a test file that sizes its own pool '
        'above one connection also carries the multi-connection tag', () {
      final offenders = <String>[];
      for (final file in _dartFilesUnderTest()) {
        if (!file.path.endsWith('_test.dart')) continue;
        final source = file.readAsStringSync();
        if (!_sizesPoolAboveOne(source)) continue;
        offenders.addAll(_untaggedPgDeclarations(file.path, source));
      }
      expect(offenders, isEmpty);
    });

    test('every pg test consuming a fixture that sizes the pool above one '
        'connection carries the multi-connection tag', () {
      final fixtures = [
        for (final file in _dartFilesUnderTest())
          if (!file.path.endsWith('_test.dart') &&
              !_isPoolOverrideSupport(file.path) &&
              _sizesPoolAboveOne(file.readAsStringSync(), fixture: true))
            file.path.split('/').last,
      ];
      expect(
        fixtures,
        isNotEmpty,
        reason: 'expected at least the perf fixture matrix to size a pool',
      );
      final offenders = <String>[];
      for (final file in _dartFilesUnderTest()) {
        if (!file.path.endsWith('_test.dart')) continue;
        final source = file.readAsStringSync();
        if (!fixtures.any(source.contains)) continue;
        offenders.addAll(_untaggedPgDeclarations(file.path, source));
      }
      expect(offenders, isEmpty);
    });
  });
}
