@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart'
    show expectClientReleaseTerminology;
import 'support/shipped_client_version.dart';

const _coordinatedFloor = '7.83.0';

void main() {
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
