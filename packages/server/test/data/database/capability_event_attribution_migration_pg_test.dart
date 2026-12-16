@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

Future<void> main() async {
  // Check the exact working-tree delta while reviewing the patch. A later
  // checkout can have unrelated migrations or no Git history at all.
  if (Platform.environment['TENTURA_ATTRIBUTION_MIGRATION_BASE']
      case final base?) {
    test(
      'Confirmation attribution changes only the registry and one new migration',
      () async {
        final result = await Process.run('bash', [
          'test/data/database/check_capability_attribution_migration_scope.sh',
          base,
        ]);
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      },
    );
  }

  test(
    'Confirmation attribution extends the unchanged migration history through 0396',
    () {
      const directory = 'lib/data/database/migration';
      final paths =
          Directory(directory)
              .listSync()
              .map((file) => file.path)
              .where(
                (path) =>
                    RegExp(r'/m[0-9]{4}\.dart$').hasMatch(path) &&
                    path.compareTo('$directory/m0396.dart') <= 0,
              )
              .toList()
            ..sort();
      // Sorted paths and contents at 386a56fc4, independent of Git availability.
      final sources = paths
          .map((path) => '$path\n${File(path).readAsStringSync()}')
          .join('\u0000');
      expect(
        sha256.convert(utf8.encode(sources)).toString(),
        '58ae4edb112328c2a8076d28179c9170bbe259c248cef8ea566ee3f343af0db6',
      );
      final versions = migrationsForTesting.map((m) => m.version).toList();
      expect(
        versions.take(paths.length).map((v) => '$directory/m$v.dart'),
        orderedEquals(paths),
      );
      expect(
        versions.length,
        greaterThan(paths.length),
        reason: 'Missing attribution migration after 0396',
      );
      final version = versions[paths.length];
      expect(int.parse(version), greaterThan(396));
      expect(versions.where((v) => v == version), hasLength(1));
      expect(File('$directory/m$version.dart').existsSync(), isTrue);
    },
  );

  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CAPABILITY_ATTRIBUTION_MIGRATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_cap_attribution',
  );
  final skip = await pgSkipReason(target);
  late Connection writer;
  setUpAll(() async {
    if (skip != null) return;
    final session = await setUpDisposablePgWriter(
      target: target,
      lastInclusiveVersion: '0396',
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    writer = session.writer;
  });

  test(
    'Confirmation attribution keeps existing confirmations anonymous and '
    'forwards named, defaults new events to named and rejects unsupported '
    'choices',
    () async {
      const column = '''
SELECT is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'person_capability_event'
  AND column_name = 'attribution'
''';
      expect(await writer.execute(column), isEmpty);
      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key) VALUES
 ('Ucapobserver1', 'Observer', '${pgTestPublicKey('attr', 1)}'),
 ('Ucaphelper001', 'Helper', '${pgTestPublicKey('attr', 2)}')
''');
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, published_at)
VALUES ('Bcaprepair001', 'Ucapobserver1', 'Repair', '', now())
''');
      Future<Result> insert(String slug, [String? choice, int source = 3]) =>
          writer.execute('''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, beacon_id
   ${choice == null ? '' : ', attribution'})
VALUES ('CE$slug', 'Ucaphelper001', 'Ucapobserver1', '$slug', $source, 'Bcaprepair001'
        ${choice == null ? '' : ", '$choice'"})
''');
      await insert('plumbing');
      await insert('forwarded', null, 1);
      // Stop at the new migration: a later upgrade must not mask a missing
      // column or a reused version in the attribution upgrade itself.
      final versions = migrationsForTesting.map((m) => m.version).toList();
      final previous = versions.indexOf('0396');
      expect(previous, isNonNegative);
      expect(
        versions.length,
        greaterThan(previous + 1),
        reason: 'Confirmation attribution needs a new migration after 0396',
      );
      final version = versions[previous + 1];
      expect(int.parse(version), greaterThan(396));
      expect(versions.where((v) => v == version), hasLength(1));
      await migrateDbSchemaThrough(writer, version);
      final columns = await writer.execute(column);
      expect(
        columns,
        hasLength(1),
        reason: 'Upgrade from 0396 must add attribution',
      );
      expect(columns.single[0], 'NO');
      expect(columns.single[1], contains("'named'"));
      await insert('transport');
      await insert('pets', 'anonymous');
      await insert('legal', 'named');
      await expectLater(
        insert('tutoring', 'other'),
        throwsA(
          isA<ServerException>().having((e) => e.code, 'SQLSTATE', '23514'),
        ),
      );
      final events = await writer.execute('''
SELECT tag_slug, attribution FROM public.person_capability_event
WHERE subject_user_id = 'Ucaphelper001' ORDER BY tag_slug
''');
      expect(events, [
        ['forwarded', 'named'],
        ['legal', 'named'],
        ['pets', 'anonymous'],
        ['plumbing', 'anonymous'],
        ['transport', 'named'],
      ]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: skip,
  );
}
