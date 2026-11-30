@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'coordinated_client_release_test.dart'
    show expectClientReleaseTerminology;

const _release = '7.78.0';
final _clientPubspec = File('../client/pubspec.yaml');

void main() {
  test(
    'the client release uses product terminology and one unsuffixed version',
    () async {
      await expectClientReleaseTerminology(Directory('../client/l10n'));
      final versionLines = _clientPubspec.readAsLinesSync().where(
        (line) => line.startsWith('version:'),
      );
      expect(versionLines, ['version: $_release']);
    },
  );

  test(
    'the default server floor matches the release and excludes older clients',
    () {
      expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
      expect(
        (compiled: kDefaultMinClientVersion, resolved: Env().minClientVersion),
        (compiled: _release, resolved: _release),
      );
      final floor = Version.parse(kDefaultMinClientVersion);
      final clientVersion = Pubspec.parse(
        _clientPubspec.readAsStringSync(),
      ).version!;
      expect(floor.compareTo(clientVersion), 0);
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
        'comments': [contains('$commentPrefix$_release)')],
        'overrides': ['$overridePrefix$_release'],
      },
    );
  });
}
