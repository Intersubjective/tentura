@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import '../support/contact_resolution_fixture.dart';
import '../support/disposable_pg_target.dart';
import '../support/forward_contact_probe.dart';
import '../support/forward_removal_harness.dart';
import '../support/hasura_pg_jwt_keys.dart';
import '../support/isolated_hasura_session.dart';
import '../support/quiet_forwards_harness.dart' show expectDeliveryStamp;
import '../support/quiet_forwards_probe.dart';

/// Through a real Hasura, role `user` can still reject a Request in their
/// inbox, but cannot change the inbox row of a Post: leaving a Post goes
/// through `postLeave`, which also declines the contact edge and sets room
/// access. A rejected update changes nothing.
/// See `docs/plans/post-and-constellation-composer-plan.md` §4.8.
const _author = 'Uhinboxauthor01';
const _member = 'Uhinboxmember01';

const _post = 'Bhinboxpost0001';
const _request = 'Bhinboxreq00001';

const _inboxNeedsMe = 0;
const _inboxRejected = 2;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_INBOX_HASURA_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_inbox_hasura',
  );

  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }
  final dockerReachable = await IsolatedHasuraSession.isDockerAvailable();

  group('Inbox status update through Hasura', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late AuthCase authCase;
    late IsolatedHasuraSession hasura;

    /// The V2 operations over the same database: dismissals go through them.
    late ForwardRemovalHarness app;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      for (final id in [_author, _member]) {
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'pk-$id')
''');
      }
      await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at)
VALUES ('$_post', '$_author', '', '', 0, 1, 1, false, now())
''');
      await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at)
VALUES ('$_request', '$_author', 'Request', '', 0, now())
''');

      final jwtKeys = loadJwtKeysForHasuraPgTests();
      authCase = AuthCase(
        _NoopUserRepository(),
        _NoopInvitationRepository(),
        env: _authEnv(target.databaseEnv, jwtKeys),
        logger: Logger('PostInboxHasuraPgTest'),
      );
      hasura = await IsolatedHasuraSession.start(
        databaseEnv: target.databaseEnv,
        jwtPublicPem: jwtKeys.publicKey,
      );
      await hasura.applyRepoMetadata();
      app = await ForwardRemovalHarness.start(target, session: session);
    });

    setUp(() async {
      await writer.execute('TRUNCATE TABLE public.inbox_item');
      await writer.execute('''
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES
  ('$_member', '$_post', $_inboxNeedsMe),
  ('$_member', '$_request', $_inboxNeedsMe)
''');
    });

    tearDownAll(() async {
      try {
        await app.stop();
        await hasura.stop();
      } finally {
        await tearDownDisposablePgWriter(session: session);
      }
    });

    Future<int> storedStatus(String beaconId) async =>
        (await writer.execute('''
SELECT status FROM public.inbox_item
WHERE user_id = '$_member' AND beacon_id = '$beaconId'
''')).single.single!
            as int;

    /// Rows the mutation reports as updated, or `0` when Hasura refuses it.
    Future<int> rejectAsMember(String beaconId) async {
      final response = await _graphql(
        hasura,
        authCase.issueAccessToken(_member).rawToken,
        '''
mutation {
  update_inbox_item(
    where: {user_id: {_eq: "$_member"}, beacon_id: {_eq: "$beaconId"}},
    _set: {status: $_inboxRejected}
  ) { affected_rows }
}
''',
      );
      if (response['errors'] != null) return 0;
      final data = response['data']! as Map<String, dynamic>;
      return (data['update_inbox_item']!
              as Map<String, dynamic>)['affected_rows']!
          as int;
    }

    test('Hasura accepts the repository metadata without dropping objects', () {
      return hasura.assertMetadataConsistent();
    });

    test('the member cannot change the inbox status of a Post', () async {
      expect(await rejectAsMember(_post), 0);
      expect(await storedStatus(_post), _inboxNeedsMe);
    });

    test('the member can still reject a Request', () async {
      expect(await rejectAsMember(_request), 1);
      expect(await storedStatus(_request), _inboxRejected);
    });

    test('the owner reads the private note but writes it only with a removal; '
        'the status and the put-away date stay writable', () async {
      final token = authCase.issueAccessToken(_member).rawToken;
      const own = '{user_id: {_eq: "$_member"}, beacon_id: {_eq: "$_request"}}';
      await writer.execute(
        "UPDATE public.inbox_item SET private_note = 'Ask me in spring' "
        "WHERE beacon_id = '$_request'",
      );
      Future<Map<String, dynamic>> update(String set) => _graphql(
        hasura,
        token,
        'mutation { update_inbox_item(where: $own, _set: $set) '
        '{ affected_rows } }',
      );
      Future<Object?> stored() async {
        final read = await _graphql(
          hasura,
          token,
          'query { inbox_item(where: $own) '
          '{ status private_note tombstone_dismissed_at } }',
        );
        expect(read['errors'], isNull);
        return ((read['data'] as Map)['inbox_item'] as List).single;
      }

      final before = await stored();
      expect((before! as Map)['private_note'], 'Ask me in spring');

      for (final refused in [
        '{private_note: "Rewritten"}',
        '{status: $_inboxRejected, private_note: "Rewritten"}',
      ]) {
        final answer = await update(refused);
        expect(answer['data'], isNull, reason: refused);
        expect(
          '${(answer['errors'] as List).first}',
          contains('private_note'),
          reason: refused,
        );
        expect(await stored(), before, reason: refused);
      }

      final status = await update('{status: $_inboxRejected}');
      expect(status['errors'], isNull);
      expect((status['data'] as Map)['update_inbox_item'], {
        'affected_rows': 1,
      });
      final putAway = await update(
        '{tombstone_dismissed_at: "2026-12-20T10:00:00Z"}',
      );
      expect(putAway['errors'], isNull);
      expect((putAway['data'] as Map)['update_inbox_item'], {
        'affected_rows': 1,
      });
      final after = (await stored())! as Map;
      expect(after['status'], _inboxRejected);
      expect(after['tombstone_dismissed_at'], isNotNull);
      expect(after['private_note'], 'Ask me in spring');
    });

    test(
      'dismiss note is owner-only; cannot-help note reaches the sender',
      () async {
        // A real forward edge makes the sender's role and visibility meaningful.
        await writer.execute(
          "UPDATE public.inbox_item SET status = 1, "
          "rejection_message = '' WHERE user_id = '$_member' "
          "AND beacon_id = '$_request'",
        );
        await writer.execute("""
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$_request', '$_author', '$_member')
""");
        final memberToken = authCase.issueAccessToken(_member).rawToken;
        final senderToken = authCase.issueAccessToken(_author).rawToken;
        final dismissed = await app.remove(
          as: _member,
          beacon: _request,
          note: 'My private dismiss note',
        );
        expect(dismissed.applied, isTrue, reason: '$dismissed');

        const noteQuery =
            '''
query {
  inbox_item(where: {user_id: {_eq: "$_member"}, beacon_id: {_eq: "$_request"}}) {
    private_note
  }
  beacon_forward_edge(where: {beacon_id: {_eq: "$_request"}}) {
    recipient_rejected
    recipient_rejection_message
  }
}
''';
        final owner = await _graphql(hasura, memberToken, noteQuery);
        expect(owner['errors'], isNull);
        expect((owner['data'] as Map)['inbox_item'], [
          {'private_note': 'My private dismiss note'},
        ]);
        final sender = await _graphql(hasura, senderToken, noteQuery);
        expect(sender['errors'], isNull);
        expect((sender['data'] as Map)['inbox_item'], isEmpty);
        expect((sender['data'] as Map)['beacon_forward_edge'], [
          {'recipient_rejected': true, 'recipient_rejection_message': ''},
        ]);
        final forged = await _graphql(hasura, senderToken, '''
mutation {
  update_inbox_item(where: {user_id: {_eq: "$_member"}, beacon_id: {_eq: "$_request"}},
    _set: {private_note: "forged"}) { affected_rows }
}
''');
        expect(forged['data'], isNull);
        expect(forged['errors'], isNotEmpty);

        // This is the existing Can't help path. It must still communicate a note.
        final rejected = await _graphql(
          hasura,
          memberToken,
          File(
            '../client/lib/features/inbox/data/gql/inbox_set_status.graphql',
          ).readAsStringSync(),
          variables: {
            'beaconId': _request,
            'status': 2,
            'rejectionMessage': 'I cannot help today',
          },
        );
        expect(rejected['errors'], isNull);
        final afterRejection = await _graphql(hasura, senderToken, noteQuery);
        expect(afterRejection['errors'], isNull);
        expect((afterRejection['data'] as Map)['inbox_item'], isEmpty);
        expect((afterRejection['data'] as Map)['beacon_forward_edge'], [
          {
            'recipient_rejected': true,
            'recipient_rejection_message': 'I cannot help today',
          },
        ]);
        final ownerAfter = await _graphql(hasura, memberToken, noteQuery);
        expect((ownerAfter['data'] as Map)['inbox_item'], [
          {'private_note': 'My private dismiss note'},
        ]);
      },
    );

    group('A dismissed Request and its sender', () {
      const sender = 'Uhinboxsender01';
      const stranger = 'Uhinboxstrang01';
      const edgeId = 'Fhinboxedge0001';

      /// Everything role `user` may read of a forward edge, relations aside.
      const readableEdgeFields = {
        'id',
        'beacon_id',
        'context',
        'sender_id',
        'recipient_id',
        'note',
        'parent_edge_id',
        'batch_id',
        'created_at',
        'recipient_rejected',
        'recipient_rejection_message',
        'cancelled_at',
        'recipient_read_at',
      };

      /// The columns of an inbox row role `user` may read.
      const readableInboxFields = {
        'user_id',
        'beacon_id',
        'context',
        'forward_count',
        'latest_forward_at',
        'latest_note_preview',
        'status',
        'rejection_message',
        'private_note',
        'before_response_terminal_at',
        'tombstone_dismissed_at',
      };

      String tokenOf(String user) => authCase.issueAccessToken(user).rawToken;

      setUpAll(() async {
        for (final id in [sender, stranger]) {
          await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', 'pk-$id')
''');
        }
      });

      setUp(() async {
        await writer.execute('DELETE FROM public.beacon_forward_edge');
        await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('$edgeId', '$_request', '$sender', '$_member')
''');
      });

      Future<Map<String, dynamic>> runDocument(
        String file,
        Map<String, Object?> variables,
      ) async {
        final response = await _graphql(
          hasura,
          tokenOf(_member),
          File(
            '../client/lib/features/inbox/data/gql/$file',
          ).readAsStringSync(),
          variables: {'beaconId': _request, ...variables},
        );
        expect(response['errors'], isNull);
        return response['data'] as Map<String, dynamic>;
      }

      /// The recipient takes the Request out of their Activity.
      Future<void> dismiss({String? note}) async {
        final answer = await app.remove(
          as: _member,
          beacon: _request,
          note: note,
        );
        expect(answer.applied, isTrue, reason: '$answer');
      }

      Future<Map<String, dynamic>> readForwards(String user) => _graphql(
        hasura,
        tokenOf(user),
        '''
query {
  beacon_forward_edge(where: {beacon_id: {_eq: "$_request"}}) {
    ${readableEdgeFields.join(' ')} blocked_recipient_name
  }
  inbox_item(where: {beacon_id: {_eq: "$_request"}}) {
    user_id status private_note
  }
}
''',
      );

      for (final note in ['', 'Too far away']) {
        test('dismissing ${note.isEmpty ? 'without' : 'with'} a note records '
            'the contact as removed', () async {
          await dismiss(note: note.isEmpty ? null : note);

          final contact = await readContact(writer, edgeId);
          expect(contact.outcome, outcomeRemoved);
          expect(contact.resolvedAt, isNotNull);
          expect(contact.readAt, isNull);
        });

        test('rejecting through the older status mutation '
            '${note.isEmpty ? 'without' : 'with'} a message names no action, '
            'so it is a removal too', () async {
          await runDocument('inbox_set_status.graphql', {
            'status': _inboxRejected,
            'rejectionMessage': note,
          });

          expect(
            (await readContact(writer, edgeId)).outcome,
            outcomeRemoved,
          );
        });
      }

      test(
        'the sender gets the same answer for a removed Request and for one '
        'that is not for its recipient; the recipient keeps their own row',
        () async {
          await dismiss(note: 'Too far away');
          expect((await readContact(writer, edgeId)).outcome, outcomeRemoved);
          final removed = await readForwards(sender);
          expect(removed['errors'], isNull);
          final data = removed['data'] as Map;
          expect(
            ((data['beacon_forward_edge'] as List).single
                as Map)['recipient_rejected'],
            isTrue,
          );
          expect(data['inbox_item'], isEmpty);

          await seedContactOutcome(writer, edgeId, outcomeNotForMe);

          expect(await readForwards(sender), removed);
          final own = await readForwards(_member);
          expect((own['data'] as Map)['inbox_item'], [
            {
              'user_id': _member,
              'status': _inboxRejected,
              'private_note': 'Too far away',
            },
          ]);
          final other = await readForwards(stranger);
          expect(other['data'], {
            'beacon_forward_edge': isEmpty,
            'inbox_item': isEmpty,
          });
        },
      );

      test('dismissing again keeps the stricter reason and stores the new '
          'note', () async {
        await dismiss();
        await seedContactOutcome(writer, edgeId, outcomeNotForMe);
        final contact = await readContact(writer, edgeId);

        await dismiss(note: 'Too far away');

        expect(await readContact(writer, edgeId), contact);
        final own = await readForwards(_member);
        expect(((own['data'] as Map)['inbox_item'] as List).single, {
          'user_id': _member,
          'status': _inboxRejected,
          'private_note': 'Too far away',
        });
        expect(
          (((own['data'] as Map)['beacon_forward_edge'] as List).single
              as Map)['recipient_rejection_message'],
          isEmpty,
        );
      });

      group('through the removal operations', () {
        /// Everything the API serves [user] about anything, by table.
        Future<Map<String, Set<String>>> served(String user) async {
          final schema = await _graphql(hasura, tokenOf(user), '''
{ __schema { types { name kind fields { name } } } }
''');
          expect(schema['errors'], isNull);
          return {
            for (final type
                in (((schema['data'] as Map)['__schema'] as Map)['types']
                        as List)
                    .cast<Map<String, dynamic>>())
              if (type['kind'] == 'OBJECT')
                type['name'] as String: {
                  for (final field in type['fields'] as List)
                    (field as Map)['name'] as String,
                },
          };
        }

        for (final direct in [false, true]) {
          test('the sender, the author and a stranger get the same answer '
              'for a removal and ${direct ? 'a direct' : 'an upgraded'} '
              '«Not for me»', () async {
            await writer.execute(
              "UPDATE public.inbox_item SET private_note = 'Too far away' "
              "WHERE beacon_id = '$_request'",
            );
            Future<List<Object?>> readings() async => [
              for (final user in [sender, _author, stranger])
                await readForwards(user),
            ];
            final untouched = await readings();
            final removal = await app.remove(as: _member, beacon: _request);
            expect(removal.applied, isTrue, reason: '$removal');
            expect(
              (await readContact(writer, edgeId)).outcome,
              outcomeRemoved,
            );
            final removed = await readings();
            expect(removed, isNot(untouched), reason: 'the sender sees that');

            final RemovalAnswer second;
            if (direct) {
              final undone = await app.undo(removal.decisionId, as: _member);
              expect(undone.applied, isTrue, reason: '$undone');
              expect(await readings(), untouched);
              second = await app.notForMe(as: _member, beacon: _request);
            } else {
              second = await app.upgrade(removal.decisionId, as: _member);
            }
            expect(second.applied, isTrue, reason: '$second');
            expect(
              (await readContact(writer, edgeId)).outcome,
              outcomeNotForMe,
            );

            expect(await readings(), removed);
            expect('$removed', isNot(contains(removal.decisionId)));
            expect('$removed', isNot(contains('Too far away')));
          });
        }

        test('nobody can query what an Undo would restore, the viewer '
            'included', () async {
          final removal = await app.remove(as: _member, beacon: _request);
          expect(removal.applied, isTrue, reason: '$removal');
          // Find wherever the server keeps the decision, by its identity.
          final keeping = <String, Set<String>>{};
          for (final row in await writer.execute('''
SELECT c.table_name, c.column_name FROM information_schema.columns c
JOIN information_schema.tables t USING (table_schema, table_name)
WHERE c.table_schema = 'public' AND t.table_type = 'BASE TABLE'
ORDER BY 1, 2
''')) {
            keeping
                .putIfAbsent(row[0]! as String, () => {})
                .add(row[1]! as String);
          }
          final places = {
            for (final MapEntry(key: table, value: columns) in keeping.entries)
              for (final column in columns)
                if ((await writer.execute(
                  Sql.named(
                    'SELECT 1 FROM public."$table" '
                    'WHERE "$column"::text = @id LIMIT 1',
                  ),
                  parameters: {'id': removal.decisionId},
                )).isNotEmpty)
                  '$table.$column',
          };
          expect(places, isNotEmpty, reason: 'the decision is kept somewhere');
          for (final user in [_member, sender, _author, stranger]) {
            final api = await served(user);
            for (final place in places) {
              final table = place.split('.').first;
              // The row the viewer already reads may carry the identity, but
              // nothing it did not serve before.
              if (table == 'inbox_item') continue;
              expect(api.keys, isNot(contains(table)), reason: user);
            }
            expect(
              keeping['inbox_item']!
                  .intersection(api['inbox_item']!)
                  .difference(readableInboxFields),
              places
                  .where((p) => p.startsWith('inbox_item.'))
                  .map((p) => p.split('.').last)
                  .toSet()
                  .intersection(api['inbox_item']!),
              reason: user,
            );
            expect(
              keeping['beacon_forward_edge']!
                  .intersection(api['beacon_forward_edge']!)
                  .difference(readableEdgeFields),
              isEmpty,
              reason: user,
            );
          }
        });
      });

      test('nobody can read or filter by how a contact was resolved', () async {
        await dismiss();
        expect((await readContact(writer, edgeId)).outcome, outcomeRemoved);
        final columns = [
          for (final row in await writer.execute(
            'SELECT column_name FROM information_schema.columns '
            "WHERE table_schema = 'public' "
            "AND table_name = 'beacon_forward_edge'",
          ))
            row.single! as String,
        ];
        final hidden = columns.where((c) => !readableEdgeFields.contains(c));
        expect(
          hidden,
          containsAll([
            'contact_outcome',
            'contact_resolved_at',
            'contact_deadline_at',
            'contact_sweep_exempt',
            QuietSpelling.deliveryColumn,
          ]),
        );
        for (final user in [sender, _member, stranger]) {
          for (final column in hidden) {
            final byValue = '{$column: {_is_null: false}}';
            final sorted = '{$column: asc}';
            for (final query in [
              'query { beacon_forward_edge { $column } }',
              'query { beacon_forward_edge(where: $byValue) { id } }',
              'query { beacon_forward_edge(order_by: $sorted) { id } }',
            ]) {
              final response = await _graphql(hasura, tokenOf(user), query);
              expect(response['data'], isNull, reason: '$user: $query');
              expect(
                '${(response['errors'] as List).first}',
                allOf(contains(column), contains('not found')),
                reason: '$user: $query',
              );
            }
          }
        }
      });

      test('everybody reads the same forward and inbox rows whatever the sweep '
          'recorded after the deadline', () async {
        final db = openDisposablePgDatabase(target);
        addTearDown(db.close);
        final sweep = buildContactResolutionSweep(
          unitOfWork: MutatingUnitOfWork(db),
          forwardEdgeRepository: ForwardEdgeRepository(db),
          trustLedger: TrustLedgerRepository(db),
          env: target.databaseEnv,
          logger: Logger('PostInboxHasuraPgTest'),
        );
        final other = await seedOtherForward(writer, edgeId);
        Future<List<Object?>> readings() async => [
          for (final user in [sender, _member, stranger])
            await readForwards(user),
        ];
        final unresolved = await readings();
        final own = (unresolved[1]! as Map)['data'] as Map;
        expect(
          ((own['beacon_forward_edge'] as List).single as Map).keys,
          unorderedEquals([...readableEdgeFields, 'blocked_recipient_name']),
        );
        expect(own['inbox_item'], [
          {
            'user_id': _member,
            'status': _inboxNeedsMe,
            'private_note': isA<Object?>(),
          },
        ]);

        for (final outcome in [
          outcomeNoEvidence,
          outcomeOpenedSilent,
          outcomePassedOver,
        ]) {
          await prepareSweepOutcome(
            writer,
            edgeId: edgeId,
            otherBeaconId: other,
            outcome: outcome,
          );
          await sweep.runDue();
          expect((await readContact(writer, edgeId)).outcome, outcome);

          expect(await readings(), unresolved, reason: 'outcome $outcome');
        }
      });

      test('nobody can read, filter by or write whether a forward was '
          'delivered quietly', () async {
        await expectDeliveryStamp(writer);
        const column = QuietSpelling.deliveryColumn;
        for (final user in [_member, sender, _author, stranger]) {
          for (final query in [
            'query { beacon_forward_edge { $column } }',
            'query { beacon_forward_edge(where: {$column: {_eq: true}}) { id } }',
            'query { beacon_forward_edge(order_by: {$column: asc}) { id } }',
            '''
mutation { update_beacon_forward_edge(where: {}, _set: {$column: true})
  { affected_rows } }
''',
            '''
mutation { insert_beacon_forward_edge(objects: [{$column: true}])
  { affected_rows } }
''',
          ]) {
            final response = await _graphql(hasura, tokenOf(user), query);
            expect(response['data'], isNull, reason: '$user: $query');
            expect(response['errors'], isNotEmpty, reason: '$user: $query');
          }
        }
        final stamps = await writer.execute(
          'SELECT DISTINCT $column FROM public.beacon_forward_edge',
        );
        expect(stamps.map((row) => row.single), [false]);
      });

      test('nobody can read where the recipient finds a forward: a quiet one '
          'and a usual one read the same', () async {
        await expectDeliveryStamp(writer);
        Future<List<Object?>> readings() async => [
          for (final user in [sender, _author, _member, stranger])
            await readForwards(user),
        ];
        final usual = await readings();
        expect(
          ((usual.first! as Map)['data'] as Map)['beacon_forward_edge'],
          hasLength(1),
          reason: 'the sender does read their forward',
        );
        await writer.runTx((tx) async {
          // The stamp never changes after the forward; only a fixture may.
          await tx.execute('SET LOCAL session_replication_role = replica');
          await tx.execute(
            'UPDATE public.beacon_forward_edge '
            "SET ${QuietSpelling.deliveryColumn} = true WHERE id = '$edgeId'",
          );
        });

        expect(await readings(), usual);

        for (final user in [sender, _author, _member, stranger]) {
          final schema = await _graphql(hasura, tokenOf(user), '''
{ query: __type(name: "query_root") { fields { name } }
  inbox: __type(name: "inbox_item") { fields { name } }
  forward: __type(name: "beacon_forward_edge") { fields { name } } }
''');
          final names = [
            for (final type in (schema['data'] as Map).values)
              for (final field in ((type as Map?)?['fields'] as List?) ?? [])
                (field as Map)['name'] as String,
          ];
          expect(names, contains('inbox_item'), reason: user);
          expect(
            names.where((name) => name.toLowerCase().contains('quiet')),
            isEmpty,
            reason: user,
          );
        }
      });

      test('nobody can read, filter or write quiets, questions and refusals, '
          'the viewer included', () async {
        final tables = await quietForwardTables(writer);
        for (final user in [_member, sender, _author, stranger]) {
          final schema = await _graphql(hasura, tokenOf(user), '''
{ __schema { types { name fields { name } inputFields { name } } } }
''');
          expect(schema['errors'], isNull);
          final names = {
            for (final type
                in (((schema['data'] as Map)['__schema'] as Map)['types']
                        as List)
                    .cast<Map<String, dynamic>>()) ...[
              type['name'] as String,
              for (final key in ['fields', 'inputFields'])
                for (final field in (type[key] as List?) ?? const [])
                  (field as Map)['name'] as String,
            ],
          };
          expect(names, contains('beacon_forward_edge'), reason: user);
          expect(
            names.where((name) => name.contains(QuietSpelling.tablePrefix)),
            isEmpty,
            reason: user,
          );
          for (final table in tables) {
            for (final query in [
              'query { $table { __typename } }',
              'query { ${table}_aggregate { aggregate { count } } }',
              'mutation { delete_$table(where: {}) { affected_rows } }',
            ]) {
              final response = await _graphql(hasura, tokenOf(user), query);
              expect(response['data'], isNull, reason: '$user: $query');
              expect(
                '${(response['errors'] as List).first}',
                contains('not found'),
                reason: '$user: $query',
              );
            }
          }
        }
      });

      test('nobody can query who opened a Request or when, the reader '
          'included', () async {
        await seedOpening(
          writer,
          userId: _member,
          beaconId: _request,
          at: DateTime.now(),
        );
        addTearDown(
          () => writer.execute('DELETE FROM public.beacon_field_seen'),
        );
        const timed = '{opened_at: {_is_null: false}}';
        for (final user in [sender, _member, stranger]) {
          for (final query in [
            'query { beacon_field_seen { beacon_id } }',
            'query { beacon_field_seen { opened_at } }',
            'query { beacon_field_seen(where: $timed) { user_id } }',
            'query { beacon_field_seen_aggregate { aggregate { count } } }',
            'subscription { beacon_field_seen { opened_at } }',
            'query { beacon { beacon_field_seens { opened_at } } }',
          ]) {
            final response = await _graphql(hasura, tokenOf(user), query);
            expect(response['data'], isNull, reason: '$user: $query');
            expect(
              '${(response['errors'] as List).first}',
              allOf(contains('beacon_field_seen'), contains('not found')),
              reason: '$user: $query',
            );
          }
        }
      });

      test("a sender's attempt to dismiss the recipient's row changes nothing, "
          "the recipient's own dismissal does", () async {
        final forged = await _graphql(hasura, tokenOf(sender), '''
mutation {
  update_inbox_item(
    where: {user_id: {_eq: "$_member"}, beacon_id: {_eq: "$_request"}},
    _set: {status: $_inboxRejected}
  ) { affected_rows }
}
''');
        expect(forged['errors'], isNull);
        expect((forged['data'] as Map)['update_inbox_item'], {
          'affected_rows': 0,
        });
        expect(await storedStatus(_request), _inboxNeedsMe);
        final untouched = await readContact(writer, edgeId);
        expect(untouched.outcome, isNull);
        expect(untouched.resolvedAt, isNull);

        await dismiss();
        expect((await readContact(writer, edgeId)).outcome, outcomeRemoved);
      });
    });
  }, skip: dockerReachable ? false : 'Docker not available');
}

Future<Map<String, dynamic>> _graphql(
  IsolatedHasuraSession hasura,
  String jwt,
  String query, {
  Map<String, Object?> variables = const {},
}) async {
  final response = await http.post(
    Uri.parse('${hasura.baseUrl}/v1/graphql'),
    headers: {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $jwt',
    },
    body: jsonEncode({'query': query, 'variables': variables}),
  );
  return jsonDecode(response.body) as Map<String, dynamic>;
}

final class _NoopUserRepository implements UserRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _NoopInvitationRepository implements InvitationRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Env _authEnv(Env base, ({String publicKey, String privateKey}) jwtKeys) => Env(
  environment: base.environment,
  pgHost: base.pgHost,
  pgPort: base.pgPort,
  pgDatabase: base.pgDatabase,
  pgUsername: base.pgUsername,
  pgPassword: base.pgPassword,
  printEnv: false,
  isDebugModeOn: false,
  publicKey: jwtKeys.publicKey,
  privateKey: jwtKeys.privateKey,
);
