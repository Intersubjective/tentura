import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:tentura_server/env.dart';

/// Ends the safe mode of semantic search and forgets the counted crashes.
/// Returns the exit code. The server must be restarted to load the encoder.
Future<int> recoverSemanticSearch(List<String> arguments) async {
  final (String type, String id)? release;
  switch (arguments) {
    case []:
      release = null;
    case ['--release', final source]
        when RegExp(r'^(statement|request|post):\S+$').hasMatch(source):
      final colon = source.indexOf(':');
      release = (source.substring(0, colon), source.substring(colon + 1));
    default:
      stderr.writeln(
        'Usage: tentura semantic_recovery '
        '[--release statement:ID|request:ID|post:ID]',
      );
      return 64;
  }

  final env = Env(
    environment: resolveServerEnvironment(Platform.environment['ENVIRONMENT']),
    printEnv: false,
  );
  final connection = await Connection.open(
    env.pgEndpoint,
    settings: env.pgEndpointSettings,
  );
  try {
    return await connection.runTx((tx) async {
      if (release case (final type, final id)) {
        final released = await tx.execute(
          Sql.named('''
UPDATE public.search_index_job SET state = 'queued', attempts = 0, available_at = now()
WHERE source_type = @type AND source_id = @id AND state = 'quarantined'
'''),
          parameters: {'type': type, 'id': id},
        );
        if (released.affectedRows == 0) {
          stderr.writeln('Not quarantined: $type:$id. Nothing was changed.');
          return 1;
        }
      }
      // A crash that no server has seen yet belongs to the past too.
      await tx.execute(
        "SELECT public.bury_semantic_encoder_runs(NULL, interval '1 second')",
      );
      await tx.execute('DELETE FROM public.semantic_encoder_crash');
      await tx.execute('DELETE FROM public.semantic_safe_mode');
      stdout.writeln('Recovered. Restart the server to load the encoder.');
      return 0;
    });
  } finally {
    await connection.close();
  }
}
