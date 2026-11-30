@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

// The selector scans source for quoted tag literals, including test bodies.
const _pg =
    'p'
    'g';
const _multiConnection =
    'multi'
    '-connection';
const _listenerSuite =
    'test/data/repository/people_tags_phantom_membership_pg_test.dart';

const _notificationCases = [
  'adding a person outside Tentura sends one private hint for the committed revision',
  'removing a person outside Tentura sends one private hint for the committed revision',
];

const _singleConnectionCases = [
  'registered members receive distinct UUIDs and a new UUID on re-addition',
  'valid stored memberships are listed and cascade with either parent while invalid sources and tag owners are rejected',
  'adding a person outside Tentura stores and lists one manual membership',
  'one batch can tag a registered person and a person outside Tentura together',
  'removing a person outside Tentura deletes the membership and decrements the count',
  'an unauthorized, merged or unknown person outside Tentura rejects the whole batch while an owned active person can be tagged',
  'merging hides a stored membership until the person is active again',
  'a tag accepts one person outside Tentura alongside 999 registered members',
  'a tag with 1000 active members rejects another person outside Tentura without writing a row',
  'adding two people outside Tentura to a tag with one slot remaining rejects the whole batch',
  'a tag with 1000 active members rejects another registered person when a slot belongs to someone outside Tentura',
  'a hidden merged membership leaves room for an active member at the tag limit',
  'people outside Tentura count as tag members on the owner’s Field',
  'listing tags with only people outside Tentura skips the registered peer visibility lookup',
  'manual tags for people outside Tentura leave every automatic tag unchanged',
];

void main() {
  test(
    'CI preserves tag membership coverage in the connection pools each case needs',
    () async {
      final pgSuites = await _select(_pg);
      final multiConnectionSuites = await _select(_multiConnection);
      expect(
        pgSuites.intersection(multiConnectionSuites),
        contains(_listenerSuite),
      );
      final listenerCases = _testNames(_listenerSuite);
      expect(
        listenerCases,
        unorderedEquals(_notificationCases),
        reason: 'Only the two notification cases belong in the listener suite.',
      );

      final suitesByCase = {
        for (final name in _singleConnectionCases) name: <String>[],
      };
      for (final path in pgSuites) {
        final source = File(path).readAsStringSync();
        // The existing declarations split long descriptions into adjacent Dart
        // string literals. Match the complete title at the test entry point.
        final declarations = source.replaceAll(RegExp(r"'\s+'"), '');
        for (final entry in suitesByCase.entries) {
          if (RegExp(
            "\\btest\\s*\\(\\s*['\"]${RegExp.escape(entry.key)}['\"]\\s*,",
          ).hasMatch(declarations)) {
            entry.value.add(path);
          }
        }
      }

      expect(
        suitesByCase.entries.where((entry) => entry.value.length != 1),
        isEmpty,
        reason: 'Each existing case must be declared once in the pg selection.',
      );
      final singleConnectionSuites = suitesByCase.values
          .expand((paths) => paths)
          .toSet();
      expect(singleConnectionSuites, hasLength(1));
      expect(
        singleConnectionSuites.intersection(multiConnectionSuites),
        isEmpty,
        reason: 'The pool-size-1 job excludes multi-connection suites.',
      );
      final singleConnectionCases = _testNames(singleConnectionSuites.single);
      expect(
        [...listenerCases, ...singleConnectionCases],
        unorderedEquals([..._notificationCases, ..._singleConnectionCases]),
        reason: 'The split must preserve every original case exactly once.',
      );
      final header = File(
        singleConnectionSuites.single,
      ).readAsStringSync().split('library;').first;
      expect(
        header,
        matches(
          RegExp("""@Tags\\s*\\(\\s*\\[\\s*['"]$_pg['"]\\s*,?\\s*\\]\\s*\\)"""),
        ),
      );
    },
  );
}

List<String> _testNames(String path) {
  final source = File(path).readAsStringSync();
  final testCall = RegExp(r'\btest\s*\(\s*');
  final string = RegExp(
    r'''(?:'(?:\$\{[^}]+\}|[^'\\]|\\.)*'|"(?:\$\{[^}]+\}|[^"\\]|\\.)*")\s*''',
  );
  final conditional = RegExp(
    r"\$\{(\w+)\s*\?\s*'([^']+)'\s*:\s*'([^']+)'\s*\}",
  );
  final names = <String>[];

  for (final call in testCall.allMatches(source)) {
    final title = StringBuffer();
    var offset = call.end;
    for (
      var fragment = string.matchAsPrefix(source, offset);
      fragment != null;
      fragment = string.matchAsPrefix(source, offset)
    ) {
      final literal = fragment[0]!.trimRight();
      title.write(literal.substring(1, literal.length - 1));
      offset = fragment.end;
    }
    final name = title.toString();
    expect(
      name.isNotEmpty && source.startsWith(',', offset),
      isTrue,
      reason: 'Could not read the test title in $path at offset ${call.end}.',
    );
    // This sentinel is registered only when Postgres is unavailable.
    if (name == 'Postgres unavailable') continue;

    final choice = conditional.firstMatch(name);
    if (choice == null) {
      names.add(name);
      continue;
    }

    // Expand the notification test using the values actually declared by its
    // loop. Counting both ternary branches alone would miss a dropped case.
    final variable = RegExp.escape(choice[1]!);
    final loop = RegExp(
      '\\bfor\\s*\\(\\s*final\\s+$variable\\s+in\\s*\\[([^\\]]*)\\]'
      r'\s*\)\s*\{\s*$',
    ).firstMatch(source.substring(0, call.start));
    expect(
      loop,
      isNotNull,
      reason: 'Could not read the cases for "$name" in $path.',
    );
    for (final value in loop![1]!.split(',').map((value) => value.trim())) {
      if (value.isEmpty) continue;
      expect(
        value,
        anyOf('true', 'false'),
        reason: 'Unexpected loop value in $path.',
      );
      names.add(
        name.replaceRange(
          choice.start,
          choice.end,
          choice[value == 'true' ? 2 : 3]!,
        ),
      );
    }
  }
  return names;
}

Future<Set<String>> _select(String tag) async {
  final result = await Process.run('python3', [
    '../../scripts/ci_select_tests.py',
    'test',
    '--tag',
    tag,
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return (result.stdout as String).trim().split('\n').toSet();
}
