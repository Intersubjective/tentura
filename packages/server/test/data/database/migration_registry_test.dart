@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:migrant/testing.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';

/// Guards the property the squashed baseline relies on: migrant picks the next
/// migration by string comparison against `MAX(schema_version.version)`, so a
/// registry whose versions do not increase in list order would silently skip
/// one. The `0161a`-style out-of-band inserts that made this sharp are gone,
/// but the next migration added after the baseline can reintroduce it.
void main() {
  final migrations = migrationsForTesting;

  test('storage retirement follows the unchanged migration history', () {
    // Freeze the sources and names at 2d26db2de629. CI checkouts can be
    // shallow, so compare the frozen history without relying on git refs.
    final history =
        Directory('lib/data/database/migration')
            .listSync()
            .whereType<File>()
            .where(
              (file) =>
                  file.uri.pathSegments.last.startsWith('m') &&
                  file.path.endsWith('.dart') &&
                  file.uri.pathSegments.last.compareTo('m0438.dart') <= 0,
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final manifest = history
        .map(
          (file) =>
              '${file.uri.pathSegments.last}:${sha256.convert(file.readAsBytesSync())}\n',
        )
        .join();
    expect(
      sha256.convert(utf8.encode(manifest)).toString(),
      '44a7e4c3aebeaf306957a218bf72da46f81bc5d09c854db37cd0e4662277fed5',
      reason: 'Historical migrations must stay byte-for-byte unchanged',
    );
    final versions = migrations.map((m) => m.version).toList();
    expect(
      versions.take(history.length),
      history.map((f) => f.uri.pathSegments.last.substring(1, 5)),
    );
    final appended = versions.skip(history.length);
    expect(
      appended,
      hasLength(1),
      reason: 'Register exactly one forward migration',
    );
    final version = appended.single;
    expect(version, '0439');
    for (final historical in versions.take(history.length)) {
      expect(historical.compareTo(version), lessThan(0));
    }
    expect(versions.last, version);
    expect(
      File('lib/data/database/migration/m$version.dart').existsSync(),
      isTrue,
    );
  });

  test('the registry starts at the squashed baseline', () {
    expect(migrations.first.version, '0193');
  });

  test('m0198 (beacon_people_seen) is registered after m0197', () {
    final versions = migrations.map((migration) => migration.version).toList();
    expect(versions, contains('0198'));
    expect(versions.indexOf('0198'), versions.indexOf('0197') + 1);
  });

  test('migrant visits every registered migration in list order', () async {
    final source = InMemory(migrations);
    expect(await source.getInitial(), same(migrations.first));
    for (var index = 0; index < migrations.length; index++) {
      final current = migrations[index];
      final next = await source.getNext(current.version);
      if (index == migrations.length - 1) {
        expect(next, isNull);
      } else {
        expect(
          migrations[index + 1].version.compareTo(current.version),
          greaterThan(0),
          reason: 'Versions must increase after ${current.version}',
        );
        expect(
          next,
          same(migrations[index + 1]),
          reason: 'migrant must not skip a migration after ${current.version}',
        );
      }
    }
  });
}
