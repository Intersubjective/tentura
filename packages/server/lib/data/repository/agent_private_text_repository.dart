import 'package:tentura_server/domain/policy/agent_exfiltration_policy.dart';

import '../database/tentura_db.dart';

final class AgentPrivateTextRepository {
  const AgentPrivateTextRepository(this._database);

  final TenturaDb _database;

  Future<AgentPrivateText> read(String ownerId) async {
    // Read one snapshot. The query parameters and result classification never
    // contain the outgoing text or any plaintext email address.
    final rows = await _database
        .customSelect(
          r'''
SELECT contact.kind,
       CASE WHEN contact.kind = 'email' THEN encode(contact.match_hmac, 'hex')
            ELSE contact.value END AS value,
       contact.hmac_key_version AS version
FROM public.phantom_contact_point AS contact
JOIN public.phantom ON phantom.id = contact.phantom_id
WHERE phantom.owner_id = $1
UNION ALL
SELECT 'note', body, NULL
FROM public.person_note
WHERE owner_id = $1
''',
          variables: [Variable.withString(ownerId)],
        )
        .get();
    final emailHashes = <({int version, String digest})>{};
    final phones = <String>[];
    final notes = <String>[];
    for (final row in rows) {
      final value = row.read<String>('value');
      switch (row.read<String>('kind')) {
        case 'email':
          emailHashes.add((version: row.read<int>('version'), digest: value));
        case 'phone':
          phones.add(value);
        case 'note':
          notes.add(value);
      }
    }
    return (emailHashes: emailHashes, phones: phones, notes: notes);
  }
}
