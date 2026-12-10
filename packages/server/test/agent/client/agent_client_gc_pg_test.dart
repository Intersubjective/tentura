@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../../support/disposable_pg_target.dart';
import 'agent_client_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_AGENT_CLIENT_GC_TEST_DB',
    defaultNamePrefix: 'tentura_test_agent_client_gc',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  setUpAll(() async {
    writer = await setUpAgentClientDatabase(target);
  });

  test(
    'the worker removes only DCR clients unused for over seven days',
    () async {
      final timestampColumns = await writer.execute('''
SELECT column_name FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'agent_client'
  AND data_type = 'timestamp with time zone'
  AND column_name IN ('created_at', 'last_used_at')
''');
      expect(
        timestampColumns.map((row) => row.single),
        unorderedEquals(['created_at', 'last_used_at']),
        reason: 'The production migration must support persisting client age.',
      );

      Future<Result> clients() => writer.execute(
        'SELECT id, created_at, last_used_at FROM public.agent_client',
      );
      final seededClients = await clients();
      final now = DateTime.timestamp();
      final registeredAt = now.subtract(const Duration(days: 8));
      final staleAt = now.subtract(const Duration(days: 7, minutes: 1));
      final recentAt = now.subtract(const Duration(days: 6));
      await writer.execute(
        Sql.named('''
INSERT INTO public.agent_client (id, kind, verified, created_at, last_used_at)
VALUES
  ('stale-dcr', 'dcr', false, @registered, @stale),
  ('recent-dcr', 'dcr', false, @registered, @recent),
  ('https://app.example/client.json', 'cimd', false, @registered, @stale)
'''),
        parameters: {
          'registered': registeredAt,
          'stale': staleAt,
          'recent': recentAt,
        },
      );

      expect(
        await clients(),
        unorderedEquals([
          ...seededClients,
          ['stale-dcr', registeredAt, staleAt],
          ['recent-dcr', registeredAt, recentAt],
          ['https://app.example/client.json', registeredAt, staleAt],
        ]),
      );

      final worker = await getIt.getAsync<TaskWorkerCase>();
      final db = getIt<TenturaDb>();
      final database = await db.withConnectionScope(
        () => db.customSelect('SELECT current_database() AS name').getSingle(),
      );
      expect(database.read<String>('name'), target.databaseName);

      // A fresh worker's first tick evaluates its scheduled jobs. The
      // disappearance of the previously verified stale row proves deletion.
      await worker.tick();
      expect(
        await clients(),
        unorderedEquals([
          ...seededClients,
          ['recent-dcr', registeredAt, recentAt],
          ['https://app.example/client.json', registeredAt, staleAt],
        ]),
      );
    },
  );
}
