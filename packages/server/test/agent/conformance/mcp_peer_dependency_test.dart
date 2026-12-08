@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:test/test.dart';

import 'mcp_peer_fixture.dart';

Future<String> _pubDeps(List<String> options) async {
  final result = await Process.run('timeout', [
    '--kill-after=2s',
    '20s',
    Platform.resolvedExecutable,
    'pub',
    'deps',
    ...options,
  ]);
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  return result.stdout as String;
}

void main() {
  test(
    'MCP peers resolve as dev dependencies and stay out of server code',
    () async {
      final production = await _pubDeps(['--style=compact', '--no-dev']);
      final packageName = RegExp(r'\b(?:mcp_dart|dart_mcp)\b');
      expect(production, isNot(matches(packageName)));

      final packageUri = RegExp('package:(?:mcp_dart|dart_mcp)/');
      final productionReferences = <String>[];
      for (final path in ['lib', 'bin']) {
        final dartSources = Directory(path)
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'));
        expect(
          dartSources,
          isNotEmpty,
          reason: 'Must scan server $path sources',
        );
        for (final file in dartSources) {
          if (packageUri.hasMatch(file.readAsStringSync())) {
            productionReferences.add(file.path);
          }
        }
      }
      expect(productionReferences, isEmpty);

      expectPeerDependency('mcp_dart');
      expectPeerDependency('dart_mcp');
      final graph =
          jsonDecode(await _pubDeps(['--json'])) as Map<String, Object?>;
      final packages = (graph['packages']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final dartMcp = packages.singleWhere(
        (package) => package['name'] == 'dart_mcp',
      );
      final version = Version.parse(dartMcp['version']! as String);
      expect(
        (
          version.major,
          version.minor,
          version.patch,
          version.preRelease.firstOrNull,
        ),
        (0, 6, 0, 'beta'),
        reason: 'dart_mcp must resolve to a 0.6.0 beta release, got $version',
      );
    },
  );
}
