@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

const _release = '7.77.0';
const _staleFloorVersions = ['7.76.0', '7.76.2'];

void main() {
  test('the client declares the patch release without a build suffix', () {
    final pubspec = File('../client/pubspec.yaml').readAsStringSync();
    final version =
        Pubspec.parse(pubspec).version ??
        fail('The client pubspec must declare a release version.');
    expect(version.isPreRelease, isFalse);
    expect(version.build, isEmpty);
    expect(version, greaterThanOrEqualTo(Version.parse(_release)));
  });

  test(
    'the client ships localized product terminology',
    () {
      final internalTerm = RegExp('phantom|фантом', caseSensitive: false);
      for (final locale in ['en', 'ru']) {
        final path = '../client/l10n/app_$locale.arb';
        final messages =
            jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
        expect(
          [
            for (final entry in messages.entries)
              if (!entry.key.startsWith('@') &&
                  entry.value is String &&
                  internalTerm.hasMatch(entry.value as String))
                entry.key,
          ],
          isEmpty,
          reason: '$path must use product terminology in user-visible strings.',
        );
      }
    },
  );

  test('the server defaults to the new client release with no override', () {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    expect(
      (compiled: kDefaultMinClientVersion, resolved: Env().minClientVersion),
      (compiled: _release, resolved: _release),
    );
  });

  test(
    'the sample environment documents a single override for the new floor',
    () {
      final lines = File('../../.env.example').readAsLinesSync();
      expect(
        {
          'floor comments': lines.where(
            (line) =>
                line.startsWith('#') &&
                line.contains('kDefaultMinClientVersion, currently '),
          ),
          'overrides': lines.where(
            (line) => line.startsWith('# MIN_CLIENT_VERSION='),
          ),
          'stale floor versions': lines.where(
            (line) => _staleFloorVersions.any(line.contains),
          ),
        },
        {
          'floor comments': [
            contains('kDefaultMinClientVersion, currently $_release)'),
          ],
          'overrides': ['# MIN_CLIENT_VERSION=$_release'],
          'stale floor versions': isEmpty,
        },
      );
    },
  );
}
