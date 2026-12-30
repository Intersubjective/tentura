@TestOn('vm')
@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a shared add-person launcher is callable from a plain page', () async {
    final entry = _findPeopleEntry();
    expect(
      entry,
      isNotNull,
      reason:
          'People has no public non-map launcher accepting both '
          'initialName and onPersonCreated',
    );
    // Only compile the direct widget call once the public declaration exists.
    // This lets the test report the missing entry as a failed requirement,
    // not as a compiler error or a fake launcher that stands in for it.
    final cache = Directory('.dart_tool')..createSync();
    final directory = cache.createTempSync('add_person_entry_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final (path, name, parameters) = entry!;
    final account = parameters.contains('accountId')
        ? 'accountId: accountId,'
        : '';
    final names = switch (parameters) {
      _ when parameters.contains('friendNames') => 'friendNames: friendNames,',
      _ when parameters.contains('namesOnMap') => 'namesOnMap: friendNames,',
      _ => '',
    };
    final target = File('${directory.path}/plain_host_test.dart')
      ..writeAsStringSync('''
import 'package:flutter/widgets.dart';
import 'package:tentura/$path' as production;
import '../../test/features/phantoms/fixtures/add_person_entry_scenarios.dart';

void main() => addPersonEntryScenarios((
  BuildContext context, {
  required String accountId,
  required Iterable<String> Function() friendNames,
  String? initialName,
  Future<void> Function(String)? onPersonCreated,
}) => production.$name(
  context,
  $account
  $names
  initialName: initialName,
  onPersonCreated: onPersonCreated,
));
''');
    // The cleanup wrapper inherits the parent test lane's lock and bounds
    // both the cold compile and its descendant processes.
    final result = await Process.run(
      '../../scripts/run_with_test_cleanup.sh',
      [
        '--timeout',
        '8m',
        '--',
        'flutter',
        'test',
        '--no-pub',
        '--dart-define=ENV=test',
        '--dart-define-from-file=env/test.env',
        '--reporter=expanded',
        target.path,
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

/// The launcher name and file are not fixed: follow an exported top-level
/// launcher used by People that accepts the two public entry options and
/// does not make callers supply map coordinates or contact-import machinery.
(String, String, Set<String>)? _findPeopleEntry() {
  final people = File(
    'lib/features/friends/ui/screen/friends_screen.dart',
  ).readAsStringSync();
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File ||
        !entity.path.endsWith('.dart') ||
        (!entity.path.contains('/ui/') &&
            !entity.path.startsWith('lib/app/'))) {
      continue;
    }
    final source = entity.readAsStringSync();
    if (!source.contains('onPersonCreated') ||
        !source.contains('initialName')) {
      continue;
    }
    final unit = parseString(content: source, path: entity.path).unit;
    for (final function in unit.declarations.whereType<FunctionDeclaration>()) {
      final name = function.name.lexeme;
      if (name.startsWith('_') || !RegExp('\\b$name\\s*\\(').hasMatch(people)) {
        continue;
      }
      final formals =
          function.functionExpression.parameters?.parameters ??
          const <FormalParameter>[];
      final optional = {
        for (final parameter in formals)
          if (parameter.isOptionalNamed) parameter.name?.lexeme,
      };
      if (!optional.containsAll(['initialName', 'onPersonCreated']) ||
          formals.any(
            (parameter) =>
                parameter.isRequiredNamed &&
                const {
                  'position',
                  'onImportContacts',
                }.contains(parameter.name?.lexeme),
          )) {
        continue;
      }
      return (
        entity.path.substring('lib/'.length),
        name,
        {
          for (final parameter in formals)
            if (parameter.isNamed && parameter.name != null)
              parameter.name!.lexeme,
        },
      );
    }
  }
  return null;
}
