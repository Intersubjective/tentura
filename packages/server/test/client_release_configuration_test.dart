@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart'
    show expectClientReleaseTerminology;

const _minimumClientVersion = '7.82.0';

void main() {
  test('the coordinated client ships one unsuffixed release version', () async {
    await expectClientReleaseTerminology(Directory('../client/l10n'));
    expect(
      File('../client/web/index.html').readAsStringSync(),
      contains('flutter_bootstrap.js?v=0.0.0-dev'),
    );

    final versions = File('../client/pubspec.yaml').readAsLinesSync().where(
      (line) => line.startsWith('version:'),
    );
    expect(versions, hasLength(1));
    // Unsuffixed (no `+build`/`-pre`) and at or above the coordinated floor:
    // a compatible patch bump must not need this test edited.
    expect(
      versions.single,
      matches(RegExp(r'^version: 7\.82\.\d+$')),
    );
  });

  test('the server defaults to the coordinated client floor', () {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    expect(
      (compiled: kDefaultMinClientVersion, resolved: Env().minClientVersion),
      (compiled: _minimumClientVersion, resolved: _minimumClientVersion),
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
        'comments': [contains('$comment$_minimumClientVersion)')],
        'overrides': ['$override$_minimumClientVersion'],
      },
    );
  });
}
