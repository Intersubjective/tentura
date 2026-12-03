import 'dart:convert';
import 'dart:io';

import 'collision_fixture.dart';
import 'path_table.dart';
import 'scenario_registry.dart';

Future<void> main(List<String> args) async {
  try {
    switch (args) {
      case ['paths']:
        stdout.writeln(
          jsonEncode([
            for (final MapEntry(key: name, value: locks) in pathTable.entries)
              {
                'name': name,
                'points': pathPoints(name),
                'locks': [
                  for (final (kind, target, condition) in locks)
                    {
                      'kind': kind.wireName,
                      'target': target,
                      'when': ?condition,
                    },
                ],
              },
          ]),
        );
      case ['check']:
        final Object? input = jsonDecode(
          await stdin.transform(utf8.decoder).join(),
        );
        exitCode = _check(input);
      case ['fixture']:
        await runCollisionFixture(pauseBeforeSeed: false);
      case ['fixture', '--pause-before=seed']:
        await runCollisionFixture(pauseBeforeSeed: true);
      case ['matrix', '--list']:
        stdout.writeln(
          jsonEncode({
            'scenarios': scenarios.values.map(describeScenario).toList(),
          }),
        );
      case ['matrix']:
        await _run('scenario_matrix.dart', const []);
      case ['matrix', final String selection, ...final rest]
          when selection.startsWith('--scenario=') &&
              (rest.isEmpty ||
                  (rest.length == 1 && rest.single == '--pause-before=run')):
        final name = selection.substring('--scenario='.length);
        if (!scenarios.containsKey(name)) {
          throw FormatException('Unknown scenario "$name"');
        }
        await _run('scenario_matrix.dart', [name, ...rest]);
      case ['soak', ...final options]:
        await _run('seeded_soak.dart', options);
      default:
        throw const FormatException(
          'Usage: dart tool/lock_gate/lock_gate.dart paths | check | fixture [--pause-before=seed] | matrix [--list | --scenario=NAME [--pause-before=run]] | soak [--seed=INTEGER] [--duration=30m]',
        );
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
  }
}

// Keep metadata queries independent of the server graph. The runner inherits
// the same streams for the fixture's interactive inspection protocol.
Future<void> _run(String script, List<String> args) async {
  final runner = await Process.start(
    Platform.resolvedExecutable,
    [Platform.script.resolve(script).toFilePath(), ...args],
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await runner.exitCode;
}

Map<String, Set<ResourceKind>> _parsePaths(Object? input) {
  if (input is! List<Object?>) {
    throw const FormatException('paths must be an array');
  }
  final paths = <String, Set<ResourceKind>>{};
  final kinds = {for (final kind in ResourceKind.values) kind.wireName: kind};
  for (final entry in input) {
    if (entry
        case {'name': final String name, 'locks': final List<Object?> locks}
        when name.trim().isNotEmpty &&
            locks.isNotEmpty &&
            !paths.containsKey(name)) {
      paths[name] = {
        for (final lock in locks) _parseKind(lock, kinds, name),
      };
    } else {
      throw FormatException(
        'Expected a unique path name and a nonempty lock list: $entry',
      );
    }
  }
  return paths;
}

ResourceKind _parseKind(
  Object? lock,
  Map<String, ResourceKind> kinds,
  String path,
) {
  if (lock case {'kind': final String name}) {
    final kind = kinds[name];
    if (kind != null) return kind;
  }
  throw FormatException('Invalid lock kind in $path: $lock');
}

Set<PathPair> _parseScenarios(Object? input, Set<String> names) {
  if (input is! List<Object?>) {
    throw const FormatException('scenarios must be an array');
  }
  return {
    for (final entry in input)
      if (entry case [
        final String first,
        final String second,
      ] when names.contains(first) && names.contains(second))
        pathPair(first, second)
      else
        throw FormatException('Expected two known paths for scenario: $entry'),
  };
}

int _check(Object? input) {
  if (input is! Map<String, Object?>) {
    throw const FormatException(
      'Expected a JSON object with scenarios and optional paths',
    );
  }
  final paths = switch (input['paths']) {
    null => pathResources,
    final other => _parsePaths(other),
  };
  final scenarios = _parseScenarios(input['scenarios'], paths.keys.toSet());
  final pairs = <Map<String, Object>>[];
  final missing = <Map<String, Object>>[];
  for (final (pair, shared) in resourcePairs(paths)) {
    final report = {
      'paths': [pair.$1, pair.$2],
      'sharedResources': [for (final kind in shared) kind.wireName],
    };
    pairs.add(report);
    if (!scenarios.contains(pair)) {
      missing.add(report);
      stderr.writeln(
        'Missing scenario for ${pair.$1} × ${pair.$2} (${shared.map((kind) => kind.wireName).join(', ')})',
      );
    }
  }
  stdout.writeln(jsonEncode({'pairs': pairs, 'missingPairs': missing}));
  return missing.isEmpty ? 0 : 1;
}
