@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart'
    show expectClientReleaseTerminology;
import 'support/shipped_client_version.dart';

final _clientPubspec = File('../client/pubspec.yaml');

void main() {
  test(
    'the client release uses product terminology and one unsuffixed version',
    () async {
      await expectClientReleaseTerminology(Directory('../client/l10n'));
      final versionLines = _clientPubspec.readAsLinesSync().where(
        (line) => line.startsWith('version:'),
      );
      expect(versionLines, [matches(RegExp(r'^version: \d+\.\d+\.\d+$'))]);
    },
  );

  test(
    'the default server floor admits the release and excludes older clients',
    () {
      expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
      expect(Env().minClientVersion, kDefaultMinClientVersion);
      expectShippedClientMeetsServerMinimum(pubspec: _clientPubspec);
      final floor = Version.parse(kDefaultMinClientVersion);
      for (final olderRelease in ['7.77.0', '7.77.9']) {
        expect(Version.parse(olderRelease), lessThan(floor));
      }
    },
  );

  test('the sample environment documents the release floor in both places', () {
    const commentPrefix = 'kDefaultMinClientVersion, currently ';
    const overridePrefix = '# MIN_CLIENT_VERSION=';
    final sample = File('../../.env.example').readAsLinesSync();
    expect(
      {
        'comments': sample.where((line) => line.contains(commentPrefix)),
        'overrides': sample.where(
          (line) => line.trimLeft().startsWith(overridePrefix),
        ),
      },
      {
        'comments': [contains('$commentPrefix$kDefaultMinClientVersion)')],
        'overrides': ['$overridePrefix$kDefaultMinClientVersion'],
      },
    );
  });
}
