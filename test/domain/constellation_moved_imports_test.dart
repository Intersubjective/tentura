// Test-only syntax checks use the workspace analyzer.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:isolate';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';

const _shared = 'lib/domain/constellation';
const _package = 'package:tentura_root/domain/constellation';
const _client = 'packages/client';
const _domain = 'features/constellation/domain';
const _all = 'constellation_rearrange_all.dart';
const _areas = 'constellation_rearrange_tag_areas.dart';
const _refinement = 'constellation_rearrange_two_tag_refinement.dart';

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
  ('$_domain/$_all', _all, null),
  (
    '$_domain/$_areas',
    _areas,
    'constellation/constellation_rearrange_tag_areas_test.dart',
  ),
  ('$_domain/$_refinement', _refinement, null),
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
  r'''^\s*(import|export)\b((?:\s|//[^\n]*\n|/\*[\s\S]*?\*/)+[^;]+);''',
  multiLine: true,
);
final _uri = RegExp(r'''['"]([^'"]+)['"]''');

Iterable<({String uri, bool isImport})> _dependencies(String source) sync* {
  for (final directive in _directive.allMatches(source)) {
    for (final uri in _uri.allMatches(directive[2]!)) {
      yield (uri: uri[1]!, isImport: directive[1] == 'import');
    }
  }
}

Iterable<String> _locations(String module) sync* {
  yield module;
  if (module == 'layout_geometry.dart') yield 'layout/$module';
}

Future<Object?> _runProbe(String probe) async {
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
  return replies.first;
}

// Pass the record in context so even the viewport enum needs no extra import.
const _twoPeople = '''
(
  egoId: 'ego',
  paths: (
    depth: {'peer': 1}, derived: {'peer': 0}, parent: {'peer': 'ego'},
    parentTier: {'peer': 1}, attributed: {'peer'}, keep: {'peer'}, ring: {},
  ),
  automaticKeptPeerIds: {'peer'}, pinnedPersonIds: {}, pinnedRequestIds: {},
  supportPersonIds: {}, anchorByNodeId: {}, priorHints: null,
  nodeSizes: {
    'ego': (width: 64, height: 64), 'peer': (width: 64, height: 64),
  },
  satelliteRequestIdsByAuthor: {}, requestAuthorById: {}, egoOwnRequestIds: {},
  spacing: 16, maxHops: 3, viewportClass: .expanded, footprints: {},
  rearrangeOwnTagPeopleByTagId: {}, rearrangeTagMagnetsByTagId: {},
)
''';

const _rearrangeFunctions = {
  'computeConstellationRearrangeAll',
  'constellationRearrangeLoosePlacementInput',
  'constellationRearrangeTagStaging',
  'constellationRearrangeTagStagingSteps',
  'constellationRearrangeTagAreaPositions',
  'constellationRearrangeTwoTagRefinementSteps',
  'applyConstellationRearrangeTwoTagRefinement',
};

// Differentiate declarations from calls without assuming any signature.
bool _definesRearrangement(AstNode node) {
  if (node
      case FunctionDeclaration(:final name) || MethodDeclaration(:final name)) {
    if (_rearrangeFunctions.contains(name.lexeme)) return true;
  }
  return node.childEntities.whereType<AstNode>().any(_definesRearrangement);
}

Iterable<String> _clientTestEdits() {
  String git(List<String> args) {
    final result = Process.runSync('git', args);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    return result.stdout.toString().trimRight();
  }

  // Include all commits since the starting revision and any pending edits.
  final base = git(['log', '-1', '--format=%H', '--grep=^tentura-']);
  expect(base, isNotEmpty, reason: 'Missing starting revision in Git history');
  final diff = git([
    'diff',
    '--no-color',
    '--no-ext-diff',
    '--unified=0',
    base,
    '--',
    '$_client/test',
  ]);
  final directive = RegExp(r'^[+-]\s*(import|export)\s+');
  return diff
      .split('\n')
      .where(
        (line) =>
            (line.startsWith('+') || line.startsWith('-')) &&
            !line.startsWith('+++ ') &&
            !line.startsWith('--- ') &&
            !directive.hasMatch(line),
      );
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
        for (final (:uri, isImport: _) in _dependencies(
          file.readAsStringSync(),
        )) {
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
      expect(await _runProbe(probe), [31, 19, 49, 31]);
    },
  );

  test(
    'plain Dart can rearrange two people with only the shared entry point',
    () async {
      expect(
        File('$_shared/$_all').existsSync(),
        isTrue,
        reason: '$_package/$_all',
      );
      final count = await _runProbe('''
import 'dart:isolate';
import '$_package/$_all';
void main(List<String> args, SendPort reply) {
  final result = computeConstellationRearrangeAll($_twoPeople);
  reply.send(result.layout.positions.length);
}
''');
      expect(count, 2);
    },
  );

  test(
    'plain Dart callers can import the shared rearrangement functions',
    () async {
      for (final module in [_all, _areas, _refinement]) {
        expect(
          File('$_shared/$module').existsSync(),
          isTrue,
          reason: '$_package/$module',
        );
      }
      // Resolve each public function through its own library. The client
      // regression suites cover how the individual stages lay people out.
      final count = await _runProbe('''
import 'dart:isolate';
import '$_package/$_all' as all;
import '$_package/$_areas' as areas;
import '$_package/$_refinement' as refinement;
void main(List<String> args, SendPort reply) {
  final functions = <Function>[
    all.computeConstellationRearrangeAll,
    all.constellationRearrangeLoosePlacementInput,
    areas.constellationRearrangeTagStaging,
    areas.constellationRearrangeTagStagingSteps,
    areas.constellationRearrangeTagAreaPositions,
    refinement.constellationRearrangeTwoTagRefinementSteps,
    refinement.applyConstellationRearrangeTwoTagRefinement,
  ];
  reply.send(functions.length);
}
''');
      expect(count, 7);
    },
  );

  test(
    'the client keeps no local geometry, sector, gather or rearrange implementation',
    () {
      final declarations = RegExp(
        r'\b(?:class|typedef|extension\s+type)\s+LPoint\b|'
        r'\barrangeConstellation(?:Sector|Gather)\s*\(\s*\{',
      );
      bool definesMovedCode(File file) {
        final source = file.readAsStringSync();
        if (declarations.hasMatch(source)) return true;
        if (!_rearrangeFunctions.any(source.contains)) return false;
        return _definesRearrangement(parseString(content: source).unit);
      }

      expect([
        for (final (old, _, _) in _modules)
          if (File('$_client/lib/$old').existsSync()) old,
        for (final file in _sources('$_client/lib'))
          if (definesMovedCode(file)) 'Duplicate declaration in ${file.path}',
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
          for (final (:uri, :isImport) in _dependencies(
            file.readAsStringSync(),
          )) {
            if (oldUris.contains(file.absolute.uri.resolve(uri))) {
              stale.add('${file.path}: $uri');
            }
            if (dir == 'lib' && isImport && uri.startsWith('$_package/')) {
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
    'client layout suites switch to shared libraries with only import or export edits',
    () {
      final elsewhere = {
        for (final dir in ['test', 'packages/server/test'])
          for (final file in _sources(dir)) file.uri.pathSegments.last,
      };
      final violations = [
        for (final line in _clientTestEdits()) 'Non-directive edit: $line',
      ];
      final suites = {
        for (final (_, module, suite) in _modules)
          if (suite != null) suite: module,
        'constellation/constellation_rearrange_all_layout_job_test.dart': null,
        'constellation/constellation_rearrange_tag_area_compact_separate_test.dart':
            null,
        'constellation/constellation_rearrange_everyone_test.dart': null,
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
        final dependencies = {
          for (final (:uri, :isImport) in _dependencies(
            file.readAsStringSync(),
          ))
            if (isImport) uri,
        };
        final paths = _locations(module);
        if (!paths.any((path) => dependencies.contains('$_package/$path'))) {
          violations.add('$suite does not import shared $module');
        }
      }
      expect(violations, isEmpty);
    },
  );
}
