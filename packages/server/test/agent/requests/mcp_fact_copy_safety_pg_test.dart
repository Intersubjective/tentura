@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';

import '../../support/pg_notification_recorder.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart'
    show expectPrivacyRefusal, privateNoteReason, savePrivateNote;
import 'mcp_fact_copy_save_fixture.dart';

Future<void> main() => lifecycleTests('fact_copy_safety', (fixture) {
  test(
    'only an approved copy spends a unit, logs once and sends the same member hints as an app copy',
    () async {
      final api = fixture().api;
      final source = await FactRoom.create(api);
      final control = await source.pin('App directions');
      final fact = await source.pin('Agent directions', files: true);
      final other = await source.pin('Different directions');
      final room = await FactRoom.create(api);
      await room.invite(user: source.author);
      final observer = await room.invite();
      final caller = await FactSession.open(
        room,
        asUser: source.author,
        confirmAll: true,
      );
      final who = caller.who;
      final target = api.oauth.target;
      final listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      addTearDown(listener.close);
      await listener.execute('LISTEN entity_changes');
      final recorder = PgNotificationRecorder(
        listener.channels['entity_changes'],
      );
      addTearDown(recorder.cancel);
      Future<List<String>> hints() async {
        await recorder.flush(
          sendBarrier: (token) async {
            await api.oauth.query(
              "SELECT pg_notify('entity_changes',@payload)",
              {
                'payload': jsonEncode({'entity': 'barrier', 'id': token}),
              },
            );
          },
        );
        final labels = <String>[];
        for (final hint in recorder.messages) {
          if (hint['id'] != room.id) continue;
          final recipients = (hint['user_ids'] as List).cast<String>();
          if (!recipients.contains(observer)) continue;
          expect(hint['actor_user_id'], anyOf(isNull, who.id));
          labels.add(
            jsonEncode([
              hint['entity'],
              hint['event'],
              recipients.toList()..sort(),
            ]),
          );
        }
        recorder.messages.clear();
        return labels..sort();
      }

      final app = await api.graphqlSuccess(who.jwt, '''
mutation { BeaconFactCardCopy(sourceFactCardId:"$control",destinationBeaconId:"${room.id}") { factCardId outcome } }
''', 'BeaconFactCardCopy');
      expect(app, containsPair('outcome', 'created'));
      final expected = await hints();
      expect(expected, contains(contains('fact_card')));
      final before = await caller.effects();
      final fields = {'fact_id': fact};
      const key = 'route-snapshot';
      expect(
        expectConfirmationRequired(
          await caller.attempt(copyFact, fields, operation: key),
        ),
        key,
      );
      expect(await caller.effects(), before);
      expect(await who.usage(), 0);
      expect(await hints(), isEmpty);
      final first = expectApplied(
        await caller.attempt(copyFact, fields, operation: key, confirm: true),
      );
      expect(first['structuredContent'], containsPair('outcome', 'created'));
      expect(
        (await room.appList(who)).map((r) => r['factText']),
        unorderedEquals(['App directions', 'Agent directions']),
      );
      expect(await hints(), expected);
      expect(await who.usage(), 1);
      final after = await caller.effects();
      expect(
        expectApplied(
          await caller.attempt(copyFact, fields, operation: key, confirm: true),
        ),
        first,
      );
      expect(await caller.effects(), after);
      expect(await hints(), isEmpty);
      expectMcpRefusal(
        await caller.attempt(
          copyFact,
          {'fact_id': other},
          operation: key,
          confirm: true,
        ),
        'operation_id_reused',
      );
      expect(await hints(), isEmpty);
      expect(await caller.effects(), after);
      expect(await who.usage(), 1);
      final log = await api.oauth.query(
        '''
SELECT grant_id::text, state FROM public.agent_operation WHERE tool=@tool AND operation_id=@key
''',
        {'tool': copyFact, 'key': key},
      );
      expect(log.single.toList(), [who.grant, 'done']);
    },
  );

  test(
    'an exhausted daily budget stops an approved copy before media or cards are retained',
    () async {
      final source = await FactRoom.create(fixture().api);
      final room = await FactRoom.create(source.api, owner: source.author);
      final caller = await FactSession.open(
        room,
        asUser: room.author,
        confirmAll: true,
      );
      final fields = {'fact_id': await source.pin('Directions', files: true)};
      final before = await caller.content();
      final key = expectConfirmationRequired(
        await caller.attempt(copyFact, fields),
      );
      await caller.who.exhaustBudget();
      expectMcpRefusal(
        await caller.attempt(copyFact, fields, operation: key, confirm: true),
        'rate_limited',
      );
      expect(await caller.content(), before);
      expect(await caller.who.usage(), 200);
    },
  );

  test(
    'negative-only approval still checks private notes inside the snapshot, not just arguments',
    () async {
      final source = await FactRoom.create(fixture().api);
      final room = await FactRoom.create(
        source.api,
        owner: await source.invite(),
      );
      final caller = await FactSession.open(room, asUser: room.author);
      const private =
          'the caretaker keeps the spare key behind the garden gate';
      const text = 'For the meeting, $private.';
      final fact = await source.pin(text, visibility: 1);
      await savePrivateNote(
        caller.who.id,
        PersonSubject.user(source.author),
        'Remember: $private on weekends.',
      );
      final before = await caller.effects();
      final fields = {'fact_id': fact};
      final key = expectPrivacyRefusal(
        await caller.attempt(copyFact, fields),
        privateNoteReason,
        [private],
      );
      expect(await caller.effects(), before);
      expect(await caller.who.usage(), 0);
      expectApplied(
        await caller.attempt(copyFact, fields, operation: key, confirm: true),
      );
      expect((await room.appList(caller.who)).single['factText'], text);
      expect(await caller.who.usage(), 1);
    },
  );
});
