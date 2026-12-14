import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const _shared = 'lib/domain/constellation';
const _package = 'package:tentura_root/domain/constellation';
const _client = 'packages/client';
const _domain = 'features/constellation/domain';

// Client library, shared library, client regression suite (under test/features).
const _modules = [
  (
    '$_domain/layout/layout_geometry.dart',
    'layout_geometry.dart',
    'constellation/constellation_layout_geometry_test.dart',
  ),
  (
    '$_domain/layout/spatial_index.dart',
    'layout/spatial_index.dart',
    'constellation/domain/spatial_index_test.dart',
  ),
  (
    '$_domain/constellation_sector_arrangement.dart',
    'constellation_sector_arrangement.dart',
    'constellation/constellation_sector_arrangement_test.dart',
  ),
  (
    '$_domain/constellation_gather.dart',
    'constellation_gather.dart',
    'constellation/constellation_gather_test.dart',
  ),
  (
    'features/graph/domain/layout/radial_hop_positions.dart',
    'radial_hop_positions.dart',
    'graph/radial_hop_positions_test.dart',
  ),
];

Iterable<File> _sources(String dir) => Directory(dir)
    .listSync(recursive: true, followLinks: false)
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'));

// Match across line breaks, including comments between a directive and its
// URI, and inspect conditional alternatives as well as the default URI.
final _directive = RegExp(
  r'''^\s*(?:import|export)\b((?:\s|//[^\n]*\n|/\*[\s\S]*?\*/)+[^;]+);''',
  multiLine: true,
);
final _uri = RegExp(r'''['"]([^'"]+)['"]''');

Iterable<String> _dependencies(String source) sync* {
  for (final directive in _directive.allMatches(source)) {
    for (final uri in _uri.allMatches(directive[1]!)) {
      yield uri[1]!;
    }
  }
}

Iterable<String> _locations(String module) sync* {
  yield module;
  if (module == 'layout_geometry.dart') yield 'layout/$module';
}

void main() {
  test(
    'the shared layout libraries have no client, field entity or UI dependency',
    () {
      final violations = <String>[];
      for (final (_, module, _) in _modules) {
        final paths = _locations(module);
        if (!paths.any((path) => File('$_shared/$path').existsSync())) {
          violations.add('Missing $_package/$module');
        }
      }
      // Include split layout helpers and anchor composition if extracted.
      for (final file in _sources(_shared)) {
        for (final uri in _dependencies(file.readAsStringSync())) {
          if (uri.startsWith('package:tentura/') ||
              uri.startsWith('package:flutter/') ||
              uri == 'dart:ui' ||
              uri.endsWith('constellation_field.dart') ||
              uri.contains('packages/client/')) {
            violations.add('${file.path} depends on $uri');
          }
        }
      }
      expect(violations, isEmpty);
    },
  );

  test(
    'plain Dart can import the shared layout and compute scene bounds',
    () async {
      // The pure part of constellation_layout need not keep its old filename.
      final part = RegExp(r'^part\s+of\b', multiLine: true);
      final sources = {
        for (final file in _sources(_shared))
          file.path.substring(_shared.length + 1): file.readAsStringSync(),
      };
      expect(
        sources.values.any(
          (source) => source.contains('constellationRenderedBounds'),
        ),
        isTrue,
        reason: 'The pure bounds calculation is not available in $_package',
      );
      final imports = [
        for (final MapEntry(key: path, value: source) in sources.entries)
          if (!part.hasMatch(source)) "import '$_package/$path';",
      ];
      final probe =
          '''
import 'dart:isolate';
${imports.join('\n')}
void main(List<String> args, SendPort reply) {
  const ConstellationPoint centre = (x: 40, y: 25);
  const ConstellationSize size = (width: 18, height: 12);
  final ConstellationBounds bounds = constellationRenderedBounds(
    centre: centre, size: size,
  );
  reply.send([bounds.left, bounds.top, bounds.right, bounds.bottom]);
}
''';
      final replies = ReceivePort();
      addTearDown(replies.close);
      await Isolate.spawnUri(
        Uri.dataFromString(probe),
        const [],
        replies.sendPort,
        packageConfig: await Isolate.packageConfig,
        onError: replies.sendPort,
        onExit: replies.sendPort,
      );
      expect(await replies.first, [31, 19, 49, 31]);
    },
  );

  test(
    'the client keeps no local geometry, sector or gather implementation',
    () {
      final declarations = RegExp(
        r'\b(?:class|typedef|extension\s+type)\s+LPoint\b|'
        r'\barrangeConstellation(?:Sector|Gather)\s*\(\s*\{',
      );
      expect([
        for (final (old, _, _) in _modules)
          if (File('$_client/lib/$old').existsSync()) old,
        for (final file in _sources('$_client/lib'))
          if (declarations.hasMatch(file.readAsStringSync()))
            'Duplicate declaration in ${file.path}',
      ], isEmpty);
    },
  );

  test(
    'client code and tests use shared layout imports instead of client paths',
    () {
      final oldUris = {
        for (final (old, _, _) in _modules) ...[
          Uri.parse('package:tentura/$old'),
          File('$_client/lib/$old').absolute.uri,
        ],
      };
      final stale = <String>[];
      final sharedImports = <String>{};
      for (final dir in ['lib', 'test']) {
        for (final file in _sources('$_client/$dir')) {
          for (final uri in _dependencies(file.readAsStringSync())) {
            if (oldUris.contains(file.absolute.uri.resolve(uri))) {
              stale.add('${file.path}: $uri');
            }
            if (dir == 'lib' && uri.startsWith('$_package/')) {
              sharedImports.add(uri.substring(_package.length + 1));
            }
          }
        }
      }
      expect(stale, isEmpty);
      for (final (_, module, _) in _modules) {
        expect(
          sharedImports,
          anyElement(isIn(_locations(module))),
          reason: module,
        );
      }
    },
  );

  test(
    'layout regression suites stay in the client and exercise their shared libraries',
    () {
      final elsewhere = {
        for (final dir in ['test', 'packages/server/test'])
          for (final file in _sources(dir)) file.uri.pathSegments.last,
      };
      final violations = <String>[];
      final suites = {
        for (final (_, module, suite) in _modules) suite: module,
        // This widget suite exercises gathering through the cubit, not a
        // direct algorithm import. It still belongs exclusively to the client.
        'constellation/constellation_gather_batch_test.dart': null,
      };
      for (final MapEntry(key: suite, value: module) in suites.entries) {
        final file = File('$_client/test/features/$suite');
        if (elsewhere.contains(file.uri.pathSegments.last)) {
          violations.add('Duplicate suite outside client: $suite');
        }
        if (!file.existsSync()) {
          violations.add('Missing ${file.path}');
          continue;
        }
        if (module == null) continue;
        final dependencies = _dependencies(file.readAsStringSync()).toSet();
        final paths = _locations(module);
        if (!paths.any((path) => dependencies.contains('$_package/$path'))) {
          violations.add('$suite does not import shared $module');
        }
      }
      expect(violations, isEmpty);
    },
  );
}
