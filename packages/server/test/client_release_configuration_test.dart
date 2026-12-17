@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart'
    show expectClientReleaseTerminology;
import 'support/shipped_client_version.dart';

const _coordinatedFloor = '7.87.2';
const _preReleaseCommit = '61c855b835458a8f59cf028fcfb2952203eb7902';

void main() {
  group('Package release versions', () {
    const releases = {
      'client': '7.87.11',
      'server': '3.0.8',
    };

    for (final MapEntry(key: package, value: version) in releases.entries) {
      test('the $package pubspec declares only version $version', () {
        final versionKey = RegExp(r'^version\s*:');
        final versions = File(
          '../$package/pubspec.yaml',
        ).readAsLinesSync().where(versionKey.hasMatch);
        expect(versions, ['version: $version']);
      });
    }

    final (base, includeWorktree) = _releaseDiffScope();
    test(
      'the release updates the server pubspec and stays within the version files',
      () async {
        final pubspecs = releases.keys.map(
          (name) => 'packages/$name/pubspec.yaml',
        );
        const versionTests = {
          'packages/server/test/client_release_configuration_test.dart',
        };
        final allowedPaths = {...pubspecs, ...versionTests};
        final changedPaths = {
          ...await _gitPaths([
            'diff',
            '--name-only',
            '--no-renames',
            '-z',
            '$base..HEAD',
            '--',
          ]),
          if (includeWorktree) ...[
            ...await _gitPaths([
              'diff',
              '--name-only',
              '--no-renames',
              '-z',
              'HEAD',
              '--',
            ]),
            ...await _gitPaths([
              'ls-files',
              '--others',
              '--exclude-standard',
              '-z',
            ]),
          ],
        };

        expect(changedPaths.difference(allowedPaths), isEmpty);
        expect(changedPaths, contains('packages/server/pubspec.yaml'));
      },
      skip: base == null
          ? 'Set TENTURA_RELEASE_BASE to check a release diff from this checkout.'
          : null,
    );
  });

  test('the coordinated client ships one unsuffixed release version', () async {
    await expectClientReleaseTerminology(Directory('../client/l10n'));
    expect(
      File('../client/web/index.html').readAsStringSync(),
      contains('flutter_bootstrap.js?v=0.0.0-dev'),
    );

    final pubspec = File('../client/pubspec.yaml');
    final versions = pubspec.readAsLinesSync().where(
      (line) => line.startsWith('version:'),
    );
    expect(versions, [matches(RegExp(r'^version: \d+\.\d+\.\d+$'))]);
    expectShippedClientMeetsServerMinimum(pubspec: pubspec);
  });

  test('the server defaults to the coordinated client floor', () {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    expect(
      (compiled: kDefaultMinClientVersion, resolved: Env().minClientVersion),
      (compiled: _coordinatedFloor, resolved: _coordinatedFloor),
    );
  });

  test('the sample environment documents the coordinated client floor', () {
    const comment = 'kDefaultMinClientVersion, currently ';
    const override = '# MIN_CLIENT_VERSION=';
    final lines = File('../../.env.example').readAsLinesSync();
    expect(
      {
        'comments': lines.where((line) => line.contains(comment)),
        'overrides': lines.where(
          (line) => line.trimLeft().startsWith(override),
        ),
      },
      {
        'comments': [contains('$comment$_coordinatedFloor)')],
        'overrides': ['$override$_coordinatedFloor'],
      },
    );
  });
}

(String?, bool) _releaseDiffScope() {
  final configuredBase = Platform.environment['TENTURA_RELEASE_BASE'];
  if (configuredBase != null) return (configuredBase, true);

  // The release runs in place on main. Check the worktree before landing and
  // the release commit after landing. Later commits may change other files.
  final result = Process.runSync(
    'git',
    ['rev-list', '--parents', '-n', '1', 'HEAD'],
    workingDirectory: '../..',
  );
  if (result.exitCode == 0) {
    final commits = (result.stdout as String).trim().split(' ');
    if (commits.first == _preReleaseCommit) return (_preReleaseCommit, true);
    if (commits.length > 1 && commits[1] == _preReleaseCommit) {
      return (_preReleaseCommit, false);
    }
  }
  return (null, false);
}

Future<Iterable<String>> _gitPaths(List<String> arguments) async {
  final result = await Process.run('git', arguments, workingDirectory: '../..');
  expect(
    result.exitCode,
    0,
    reason: 'git ${arguments.join(' ')}: ${result.stderr}',
  );
  return (result.stdout as String)
      .split('\x00')
      .where((path) => path.isNotEmpty);
}
