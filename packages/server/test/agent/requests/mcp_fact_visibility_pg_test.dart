@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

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
