@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

const _release = '7.77.0';
const _staleFloorVersions = ['7.76.0', '7.76.2'];

void main() {
  test(
    'the client ships a plain minor release version and localized product terminology',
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

      final pubspec = File('../client/pubspec.yaml').readAsLinesSync();
      expect(
        pubspec.where((line) => line.startsWith('version:')),
        ['version: $_release'],
      );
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
