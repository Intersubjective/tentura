@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/exception.dart';

import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('fact_visibility', (fixture) {
  test(
    'publishing and withdrawing a Fact toggles recipient lists while member lists retain the same revision',
    () async {
      final room = await FactRoom.create(fixture().api);
      final fact = await room.pin('Orchard route', visibility: 1);
      final member = await FactSession.open(room);
      final recipient = await factReader(
        room.api,
        await room.invite(member: false),
      );
      Future<void> check(int visibility) async {
        final expected = [if (visibility == 0) fact];
        expect((await room.appList(recipient)).map((r) => r['id']), expected);
        final list = await recipient.read(factsList, {'request_id': room.id});
        expect(jsonRows(list['items']).map((r) => r['id']), expected);

        final appRows = await room.appList(member.who);
        final memberList = await member.who.read(factsList, {
          'request_id': room.id,
        });
        for (final rows in [appRows, jsonRows(memberList['items'])]) {
          expect(rows.map((r) => r['id']), [fact]);
          expect(rows.single['visibility'], visibility);
        }
        final row = appRows.single;
        expect(row['revisionSeq'], 1);
        expectDetail(await member.get(fact), row);
      }

      await check(1);
      for (final visibility in [0, 1]) {
        await member.apply(setVisibility, {
          'fact_id': fact,
          'visibility': visibility,
        });
        await check(visibility);
      }
    },
  );

  test(
    'publishing stored private text asks first and is bound to the text that was checked',
    () async {
      final room = await FactRoom.create(fixture().api);
      const private =
          'the caretaker keeps the spare key behind the garden gate';
      final fact = await room.pin('For the meeting, $private.', visibility: 1);
      final member = await FactSession.open(room);
      await savePrivateNote(
        member.who.id,
        PersonSubject.user(room.author),
        'Remember: $private on weekends.',
      );
      final fields = {'fact_id': fact, 'visibility': 0};
      final before = await member.effects();
      final stale = expectPrivacyRefusal(
        await member.attempt(setVisibility, fields),
        privateNoteReason,
        [private],
      );
      expect(await member.effects(), before);
      await room.edit(fact, 'By the gate, $private.');
      expectMcpRefusal(
        await member.attempt(
          setVisibility,
          fields,
          operation: stale,
          confirm: true,
        ),
        'operation_id_reused',
      );
      await expectLater(
        room.cards.setVisibility(
          factCardId: fact,
          beaconId: room.id,
          actorUserId: member.who.id,
          visibility: 0,
          expectedRevisionSeq: 1,
        ),
        throwsA(isA<BeaconFactCardEditConflictException>()),
      );
      expect((await member.card(fact))['visibility'], 1);
      final key = expectPrivacyRefusal(
        await member.attempt(setVisibility, fields),
        privateNoteReason,
        [private],
      );
      Future<Object?> confirm() async => expectApplied(
        await member.attempt(
          setVisibility,
          fields,
          operation: key,
          confirm: true,
        ),
      );
      final applied = await confirm();
      expect((await member.card(fact))['visibility'], 0);
      await room.edit(fact, 'Later text', base: 2);
      expect(await confirm(), applied);
      // Withdrawing shares nothing.
      await member.apply(setVisibility, {'fact_id': fact, 'visibility': 1});
      expect((await member.card(fact))['visibility'], 1);
    },
  );

  test('a Post member cannot publish a Chat Fact outside Chat', () async {
    final room = await FactRoom.create(fixture().api, post: true);
    final member = await FactSession.open(room);
    final fact = await room.pin('Orchard route');
    final before = await member.effects();
    refused(
      await member.attempt(setVisibility, actionFields(setVisibility, fact)),
    );
    expect(await member.effects(), before);
    expect((await member.card(fact))['visibility'], 1);
  });
});
