import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/env.dart';

const _header =
    'grant_id,day,people_added,invites_prepared,invite_merges,'
    'requests_published,admissions,undos';

// Aggregate in the database, so only grant keys, days and counts reach the CLI.
const _report = '''
WITH created_phantom_effects AS (
  SELECT grant_id, tool, operation_id, entity_id
  FROM public.agent_operation_effect
  WHERE tool IN ('tentura_people_add', 'tentura_invites_prepare')
    AND entity_kind = 'phantom' AND outcome = 'created'
), preparing_grants AS (
  -- Repeated preparations for a phantom must not multiply a merge row.
  SELECT DISTINCT grant_id, entity_id AS phantom_id
  FROM created_phantom_effects
  WHERE tool = 'tentura_invites_prepare'
), events AS (
  SELECT e.grant_id, o.created_at AS occurred_at, e.tool AS metric
  FROM created_phantom_effects e
  JOIN public.agent_operation o USING (grant_id, tool, operation_id)
  UNION ALL
  SELECT g.grant_id, m.created_at, 'invite_merge'
  FROM public.phantom_merge m
  JOIN preparing_grants g ON g.phantom_id = m.phantom_id
  WHERE m.origin IN (1, 2) AND m.undone_at IS NULL
  UNION ALL
  SELECT grant_id, created_at, tool
  FROM public.agent_operation
  WHERE state = 'done' AND tool = 'tentura_request_publish'
  UNION ALL
  -- A completed accept may mean standby or already admitted. Older operations
  -- without a recorded effect cannot distinguish these outcomes.
  SELECT o.grant_id, o.created_at, o.tool
  FROM public.agent_operation o
  JOIN public.agent_operation_effect e USING (grant_id, tool, operation_id)
  WHERE o.state = 'done' AND o.tool = 'tentura_offer_accept'
    AND e.entity_kind = 'admission' AND e.outcome = 'accepted'
  UNION ALL
  SELECT grant_id, undone_at, 'undo'
  FROM public.agent_operation
  WHERE undone_at IS NOT NULL
)
SELECT grant_id, to_char(occurred_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') AS day,
       count(*) FILTER (WHERE metric = 'tentura_people_add') AS people_added,
       count(*) FILTER (WHERE metric = 'tentura_invites_prepare') AS invites_prepared,
       count(*) FILTER (WHERE metric = 'invite_merge') AS invite_merges,
       count(*) FILTER (WHERE metric = 'tentura_request_publish') AS requests_published,
       count(*) FILTER (WHERE metric = 'tentura_offer_accept') AS admissions,
       count(*) FILTER (WHERE metric = 'undo') AS undos
FROM events
GROUP BY grant_id, day
ORDER BY grant_id, day
''';

Future<void> main() async {
  final env = Env(
    environment: Environment.test,
    printEnv: false,
    isDebugModeOn: false,
  );
  final connection = await Connection.open(
    env.pgEndpoint,
    settings: env.pgEndpointSettings,
  );
  try {
    final rows = await connection.execute(_report);
    stdout.writeln(_header);
    for (final row in rows) {
      stdout.writeln(row.join(','));
    }
    await stdout.flush();
  } finally {
    await connection.close();
  }
}
