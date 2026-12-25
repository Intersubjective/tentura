import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/domain/entity/semantic_health.dart';

final class SemanticHealthRepository {
  const SemanticHealthRepository(this._database);

  final TenturaDb _database;

  Future<SemanticHealth> read() async {
    final row = await _database
        .customSelect(
          r'''
SELECT EXISTS (SELECT FROM public.semantic_safe_mode) AS safe_mode,
  count(*) FILTER (WHERE state <> 'quarantined')::integer AS queued,
  count(*) FILTER (WHERE state = 'quarantined')::integer AS quarantined,
  public.recent_semantic_encoder_crashes(now()) AS crashes
FROM public.search_index_job
WHERE encoder_version = $1 AND background_version = $2
''',
          variables: [
            Variable.withString(kEncoderVersion),
            Variable.withString(kBackgroundVersion),
          ],
        )
        .getSingle();
    return (
      safeMode: row.read<bool>('safe_mode'),
      queuedJobs: row.read<int>('queued'),
      quarantinedRevisions: row.read<int>('quarantined'),
      recentCrashes: row.read<int>('crashes'),
    );
  }
}
