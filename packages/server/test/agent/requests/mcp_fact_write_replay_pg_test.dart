@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';

import '../../support/pg_notification_recorder.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_write_safety', (fixture) {
  for (final tool in factWrites.values) {
    group(tool, () {
      late FactRoom room;
      late String fact;
      late JsonObject fields;
      setUp(() async {
        room = await FactRoom.create(fixture().api);
        fact = await revisedCard(room);
        fields = actionFields(tool, fact);
      });

      for (final all in [false, true]) {
        test(
          '${all ? 'all-outward' : 'negative-only'} approval, retries and changed arguments allow exactly one charged effect',
          () async {
            final session = await FactSession.open(room, confirmAll: all);
            final caller = session.who;
            final other = await room.pin('Alternate card');
            final before = await session.effects();
            const key = 'route-change';
            final prompt = all || tool == removeFact;
            if (prompt) {
              expect(
                expectConfirmationRequired(
                  await session.attempt(tool, fields, operation: key),
                ),
                key,
              );
              expect(await session.effects(), before);
              expect(await caller.usage(), 0);
            }
            final first = expectApplied(
              await session.attempt(
                tool,
                fields,
                operation: key,
                confirm: prompt,
              ),
            );
            final after = await session.effects();
            expect(await caller.usage(), 1);
            final cards = await room.appList(caller);
            expect(
              cards,
              hasLength(
                tool == pinFact
                    ? 3
                    : tool == removeFact
                    ? 1
                    : 2,
              ),
            );
            if (tool == removeFact) {
              expect(cards.single['id'], other);
            } else if (tool == pinFact) {
              expect(
                cards.where((r) => r['factText'] == fields['text']),
                hasLength(1),
              );
            } else {
              final row = await session.card(fact);
              expect(row['revisionSeq'], tool == setVisibility ? 2 : 3);
              switch (tool) {
                case correctFact:
                  expect(row['factText'], fields['text']);
                case restoreFact:
                  expect(row['factText'], 'Original directions');
                case setVisibility:
                  expect(row['visibility'], 0);
                case addAttachment:
                  expect(appFiles(row), hasLength(1));
              }
            }
            final replay = await session.attempt(
              tool,
              fields,
              operation: key,
              confirm: prompt,
            );
            expect(expectApplied(replay), first);
            expect(await session.effects(), after);
            final changed = {
              ...fields,
              ...switch (tool) {
                pinFact || correctFact => {'text': 'Different directions'},
                restoreFact => {'from_seq': 2},
                setVisibility => {'visibility': 1},
                removeFact => {'fact_id': other},
                addAttachment => {'file': picture(factFiles['map.png'])},
                _ => throw ArgumentError(tool),
              },
            };
            expectMcpRefusal(
              await session.attempt(
                tool,
                changed,
                operation: key,
                confirm: prompt,
              ),
              'operation_id_reused',
            );
            expect(await session.effects(), after);
            expect(await caller.usage(), 1);
            final log = await room.api.oauth.query(
              '''
SELECT grant_id::text, state FROM public.agent_operation
WHERE tool=@tool AND operation_id=@key''',
              {'tool': tool, 'key': key},
            );
            expect(log.single.toList(), [caller.grant, 'done']);
          },
        );
      }

      test('approval cannot override an exhausted outward budget', () async {
        final session = await FactSession.open(room, confirmAll: true);
        final before = await session.effects();
        final key = expectConfirmationRequired(
          await session.attempt(tool, fields),
        );
        await room.api.oauth.query(
          '''
INSERT INTO public.agent_budget_usage(grant_id, utc_day, units)
VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 200)''',
          {'grant': session.who.grant},
        );
        expectMcpRefusal(
          await session.attempt(tool, fields, operation: key, confirm: true),
          'rate_limited',
        );
        expect(await session.effects(), before);
        expect(await session.who.usage(), 200);
      });

      test(
        'only an applied change refreshes another member, with the same hints as the app',
        () async {
          final session = await FactSession.open(room, confirmAll: true);
          final control = await revisedCard(room);
          final observer = await room.invite();
          final target = room.api.oauth.target;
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
          Future<void> barrier(String key) => room.api.oauth.query(
            "SELECT pg_notify('entity_changes',@payload)",
            {
              'payload': jsonEncode({'entity': 'barrier', 'id': key}),
            },
          );
          Future<List<String>> hints() async {
            await recorder.flush(sendBarrier: barrier);
            final labels = <String>[];
            for (final hint in recorder.messages) {
              if (hint['id'] != room.id) continue;
              final recipients = (hint['user_ids'] as List).cast<String>();
              if (!recipients.contains(observer)) continue;
              expect(hint['actor_user_id'], anyOf(isNull, session.who.id));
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

          await _appAction(session, control, tool);
          final expected = await hints();
          expect(expected, contains(contains('fact_card')));
          final key = expectConfirmationRequired(
            await session.attempt(tool, fields),
          );
          expect(await hints(), isEmpty);
          final result = expectApplied(
            await session.attempt(tool, fields, operation: key, confirm: true),
          );
          expect(await hints(), expected);
          expect(
            expectApplied(
              await session.attempt(
                tool,
                fields,
                operation: key,
                confirm: true,
              ),
            ),
            result,
          );
          expect(await hints(), isEmpty);
        },
      );
    });
  }

  for (final tool in [pinFact, correctFact, restoreFact]) {
    test(
      '$tool asks before sharing a private note even with negative-only approval',
      () async {
        final room = await FactRoom.create(fixture().api);
        const private =
            'the caretaker keeps the spare key behind the garden gate';
        const text = 'For the meeting, $private.';
        // Restore takes no text argument: only the historical revision
        // contains the fragment, never the current card or the payload.
        final fact = await room.pin(
          tool == restoreFact ? text : 'Original directions',
          visibility: 1,
        );
        await room.edit(fact, 'Current directions');
        final session = await FactSession.open(room);
        await savePrivateNote(
          session.who.id,
          PersonSubject.user(room.author),
          'Remember: $private on weekends.',
        );
        final fields = {
          ...actionFields(tool, fact),
          if (tool != restoreFact) 'text': text,
        };
        final before = await session.effects();
        final key = expectPrivacyRefusal(
          await session.attempt(tool, fields),
          privateNoteReason,
          [private],
        );
        expect(await session.effects(), before);
        expect(await session.who.usage(), 0);
        expectApplied(
          await session.attempt(tool, fields, operation: key, confirm: true),
        );
        expect(
          (await room.appList(
            session.who,
          )).where((r) => r['factText'] == text),
          hasLength(1),
        );
        if (tool == restoreFact) {
          expect((await session.card(fact))['revisionSeq'], 3);
          expect((await session.history(fact)).first['restoredFromSeq'], 1);
        }
        expect(await session.who.usage(), 1);
      },
    );
  }

  test(
    'MCP reads follow app correction, restoration and removal of an agent pin',
    () async {
      final room = await FactRoom.create(fixture().api);
      final session = await FactSession.open(room);
      final id =
          (await session.apply(pinFact, pinFields('First route')))['fact_id']!
              as String;
      await session.appCorrect(id, 1, 'Second route');
      expect((await session.get(id))['factText'], readText('Second route'));
      expect(
        await session.mutate(
          'Restore',
          'factCardId:"$id", fromSeq:1, baseRevisionSeq:2',
        ),
        3,
      );
      expect((await session.get(id))['factText'], readText('First route'));
      expect((await session.history(id)).first['restoredFromSeq'], 1);
      expect(await session.mutate('Remove', 'factCardId:"$id"'), isTrue);
      refused(await session.who.call(factGet, target(room.id, id)));
      expect(
        (await session.who.read(factsList, {'request_id': room.id}))['items'],
        isEmpty,
      );
    },
  );
});

/// The UI stages its image and commits the snapshot via Correct. Compare the
/// resulting notifications, not the staging call, with the single MCP action.
Future<void> _appAction(FactSession session, String id, String tool) async {
  final card = 'factCardId:"$id"';
  switch (tool) {
    case pinFact:
      expect(
        await session.mutate(
          'Pin',
          'factText:"Fresh directions", visibility:1',
        ),
        isTrue,
      );
    case correctFact:
      await session.appCorrect(id, 2, 'New directions');
    case restoreFact:
      expect(
        await session.mutate('Restore', '$card, fromSeq:1, baseRevisionSeq:2'),
        3,
      );
    case removeFact:
      expect(await session.mutate('Remove', card), isTrue);
    case setVisibility:
      expect(
        await session.mutate('SetVisibility', '$card, visibility:0'),
        isTrue,
      );
    case addAttachment:
      final file = picture();
      final upload = await session.room.cards.uploadAttachment(
        actorUserId: session.who.id,
        beaconId: session.room.id,
        attachmentBytes: Stream<Uint8List>.value(
          base64Decode(file['base64']! as String),
        ),
        attachmentFilename: file['name']! as String,
        attachmentMimeType: 'image/png',
      );
      expect(
        await session.mutate(
          'Correct',
          '$card, newText:"Current directions", '
              'baseRevisionSeq:2, attachmentsJson:${jsonEncode('[$upload]')}',
        ),
        3,
      );
  }
}
