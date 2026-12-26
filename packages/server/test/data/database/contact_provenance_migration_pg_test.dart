@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/pg_test_public_keys.dart';

const _author = 'Uprovauthor01';
const _request = 'Bprovrequest1';

/// The schema version whose forward edges carry no provenance of their own.
const _beforeProvenance = '0427';

/// Forward edges written before the server recorded where an edge came from:
/// the upgrade must recognise the ones an author invitation already uses,
/// whatever became of that invitation and whether or not the edge is exempt
/// from the ignored-contact sweep.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONTACT_PROVENANCE_MIGRATION_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_contact_provenance',
  );
  final skip = await pgSkipReason(target);

  group('Forward edges from before the upgrade', () {
    late DisposablePgWriterSession session;
    late Connection writer;

    // Invite status (NULL: never invited) and warmth of each recipient.
    const people = <String, (int?, bool)>{
      'Uprovpendwarm': (0, true),
      'Uprovpendcold': (0, false),
      'Uprovacccold1': (1, false),
      'Uprovdeclcold': (2, false),
      'Uprovwdrncold': (3, false),
      'Uprovexpwarm1': (4, true),
      'Uprovsupcold1': (5, false),
      'Uprovordinary': (null, false),
    };
    String edgeOf(String user) => 'F${user.substring(1)}';

    setUpAll(() async {
      session = await setUpDisposablePgWriter(
        target: target,
        lastInclusiveVersion: _beforeProvenance,
      );
      writer = session.writer;
      for (final (i, id) in [_author, ...people.keys].indexed) {
        await writer.execute(
          Sql.named(
            'INSERT INTO public."user" (id, display_name, public_key) '
            'VALUES (@id, @id, @key)',
          ),
          parameters: {'id': id, 'key': pgTestPublicKey('prov', i + 1)},
        );
      }
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_request', '$_author', 'Move the piano', '', 0)
''');
      for (final MapEntry(key: user, value: (status, warm)) in people.entries) {
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, contact_sweep_exempt)
VALUES (@edge, '$_request', '$_author', @user, @warm)
'''),
          parameters: {'edge': edgeOf(user), 'user': user, 'warm': warm},
        );
        if (status == null) continue;
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_author_invite
  (beacon_id, inviter_id, invitee_id, forward_edge_id, warm, status)
VALUES ('$_request', '$_author', @user, @edge, @warm, @status::smallint)
'''),
          parameters: {
            'edge': edgeOf(user),
            'user': user,
            'warm': warm,
            'status': status,
          },
        );
      }
      await migrateDbSchema(writer);
      await installForwardKindProbe(writer);
    });

    tearDownAll(() async => tearDownDisposablePgWriter(session: session));

    test('every edge an author invitation uses is an invitation, and the one '
        'nobody was invited on is an ordinary forward', () async {
      expect(
        {
          for (final user in people.keys)
            user: await forwardKind(writer, edgeOf(user)),
        },
        {
          for (final MapEntry(key: user, value: (status, _)) in people.entries)
            user: status == null ? ordinaryForward : authorInvitation,
        },
      );
    });
  }, skip: skip);
}
