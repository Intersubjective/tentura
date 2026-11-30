@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:pub_semver/pub_semver.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

const _staleFloorVersions = ['7.76.0', '7.76.2'];

void main() {
  late List<String> sampleEnv;
  late Version floor;
  setUpAll(() {
    const prefix = '# MIN_CLIENT_VERSION=';
    sampleEnv = File('../../.env.example').readAsLinesSync();
    final overrides = sampleEnv.where((line) => line.startsWith(prefix));
    expect(
      overrides,
      hasLength(1),
      reason: '.env.example must document one $prefix entry',
    );
    floor = Version.parse(overrides.single.substring(prefix.length));
  });

  test('the client declares the patch release without a build suffix', () {
    final pubspec = File('../client/pubspec.yaml').readAsStringSync();
    final version =
        Pubspec.parse(pubspec).version ??
        fail('The client pubspec must declare a release version.');
    expect(version.isPreRelease, isFalse);
    expect(version.build, isEmpty);
    expect(version, greaterThanOrEqualTo(floor));
  });

  test('the server defaults to the new client release with no override', () {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    expect(
      (compiled: kDefaultMinClientVersion, resolved: Env().minClientVersion),
      (compiled: '$floor', resolved: '$floor'),
    );
  });

  test(
    'the sample environment documents a single override for the new floor',
    () {
      expect(
        {
          'floor comments': sampleEnv.where(
            (line) =>
                line.startsWith('#') &&
                line.contains('kDefaultMinClientVersion, currently '),
          ),
          'stale floor versions': sampleEnv.where(
            (line) => _staleFloorVersions.any(line.contains),
          ),
        },
        {
          'floor comments': [
            contains('kDefaultMinClientVersion, currently $floor)'),
          ],
          'stale floor versions': isEmpty,
        },
      );
    },
  );
}
