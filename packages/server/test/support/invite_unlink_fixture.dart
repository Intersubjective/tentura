import 'package:postgres/postgres.dart';

import 'pg_test_public_keys.dart';

const otherConnectionId = 'Uac011ec70001';

/// An invitation can only be undone if the inviter has another mutual tie.
/// Keep that tie separate from the pair whose votes the test exercises.
Future<void> seedOtherConnection(Session writer, String owner) async {
  await writer.execute(
    Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Other connection', @key) ON CONFLICT (id) DO NOTHING
'''),
    parameters: {'id': otherConnectionId, 'key': pgTestPublicKey('oc', 8)},
  );
  await writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@owner, @id, 1), (@id, @owner, 1) ON CONFLICT DO NOTHING
'''),
    parameters: {'owner': owner, 'id': otherConnectionId},
  );
}
