@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_reconcile_fixture.dart';

Future<void> main() => registerGrantTests('activity_marks', (fixture) {
  test(
    'seen and unseen affect only the read mark; unread also restores cleared information',
    () async {
      final room = await FactRoom.create(fixture());
      final v = await actor(fixture(), room.author);
      final id = await v.info(room.id, cleared: true);
      final before = await v.receipt(room.id, id);
      expect(before['clearedAt'], isNotNull);
      expect(before['seenAt'], isNull);
      Future<void> check(
        String tool,
        int count,
        Matcher mark,
        Object? cleared,
      ) async {
        expect((await v.apply(tool, receiptIds(id)))['changed'], count);
        final row = await v.receipt(room.id, id);
        expect(row, containsPair('seenAt', mark));
        expect(row, containsPair('clearedAt', cleared));
      }

      await check(seen, 1, isNotNull, before['clearedAt']);
      final first = (await v.receipt(room.id, id))['seenAt'];
      await check(seen, 0, equals(first), before['clearedAt']);
      await check(unseen, 1, isNull, before['clearedAt']);
      await check(seen, 1, isNotNull, before['clearedAt']);
      await check(unread, 1, isNull, null);
    },
  );
  test('unread does not reset a seen live obligation', () async {
    final o = await AdmissionOffer.create(fixture());
    final v = await actor(fixture(), o.author);
    final id = await v.event(o.id, 'help_offer_submitted');
    expect(
      await v.mutate('attentionMarkSeen', 'attentionMarkSeen(ids:["$id"])'),
      1,
    );
    final before = await v.receipt(o.id, id);
    expect(before['seenAt'], isNotNull);
    expect((await v.apply(unread, receiptIds(id)))['changed'], 0);
    expect(await v.receipt(o.id, id), before);
  });
  for (final tool in [seen, unseen, unread]) {
    test('$tool rejects 201 ids atomically and hides ownership', () async {
      final room = await FactRoom.create(fixture());
      final v = await actor(fixture(), room.author);
      final other = await actor(fixture(), await room.invite());
      final ids = await v.infos(
        room.id,
        count: 201,
        read: tool != seen,
        cleared: tool == unread,
      );
      final foreign = await other.info(
        room.id,
        read: tool != seen,
        cleared: tool == unread,
      );
      Future<List<Object?>> receipts() async => [
        await v.allHistory(room.id),
        await other.allHistory(room.id),
      ];
      final before = await receipts();
      final unknown = await v.apply(tool, receiptIds(generateId('N')));
      expect(unknown, containsPair('changed', 0));
      expect(await v.apply(tool, receiptIds(foreign)), unknown);
      await v.refused(tool, {'ids': ids});
      expect(await receipts(), before);
      expect(
        (await v.apply(tool, {'ids': ids.take(200).toList()}))['changed'],
        200,
      );
    });
  }
  test(
    'Request seen leaves other Requests and other members alone and clears nothing',
    () async {
      final room = await FactRoom.create(fixture());
      final v = await actor(fixture(), room.author);
      final other = await actor(fixture(), await room.invite());
      final second = await FactRoom.create(fixture(), owner: v.id);
      final ids = await v.infos(room.id, count: 2);
      final outside = await v.info(second.id);
      final foreign = await other.info(room.id);
      expect((await v.apply(requestSeen, request(room.id)))['changed'], 2);
      for (final id in ids) {
        final row = await v.receipt(room.id, id);
        expect(row['seenAt'], isNotNull);
        expect(row['clearedAt'], isNull);
      }
      expect((await v.receipt(second.id, outside))['seenAt'], isNull);
      expect((await other.receipt(room.id, foreign))['seenAt'], isNull);
    },
  );
  test(
    'Activity read all clears optional updates only on that surface; reading all keeps obligations live',
    () async {
      final o = await AdmissionOffer.create(fixture());
      final v = await actor(fixture(), o.author);
      final room = await v.forwarded();
      final optional = await v.info(room.id);
      final mine = await v.info(o.id);
      final obligation = await v.event(o.id, 'help_offer_submitted');
      await v.apply(allSeen, {'surface': 'activity'});
      final row = await v.receipt(room.id, optional);
      expect(row['seenAt'], isNotNull);
      expect(row['clearedAt'], isNotNull);
      expect((await v.receipt(o.id, mine))['seenAt'], isNull);
      // Live obligations put their Request on My Work, not Activity.
      await v.apply(allSeen);
      final covered = await v.receipt(o.id, mine);
      expect(covered['seenAt'], isNotNull);
      expect(covered['clearedAt'], isNotNull);
      final live = await v.receipt(o.id, obligation);
      expect(live['seenAt'], isNotNull);
      expect(live['clearedAt'], isNull);
      expect(await v.outstanding(o.id), contains('helpOfferSubmitted'));
    },
  );
  test(
    'People and update markers agree with the app and only authorized roles see update readers',
    () async {
      final api = fixture();
      final room = await FactRoom.create(api);
      final steward = await room.invite();
      await promoteSteward(api, room, steward);
      final editor = await actor(api, await room.invite());
      final member = await actor(api, await room.invite());
      await editor.mutate(
        'BeaconRoomNowLineUpdate',
        'BeaconRoomNowLineUpdate(beaconId:"${room.id}",text:"Meet outside",baseRevision:0){ updatedBy }',
      );
      DateTime at(Object? row) =>
          DateTime.parse((row! as JsonObject)['seenAt']! as String).toUtc();
      // Only the people who run the Request have a People marker. The app's
      // marker never moves back, so an old read-through returns the stored one.
      final lead = await actor(api, steward);
      final people = await lead.apply(peopleSeen, request(room.id));
      expect(
        at(
          await lead.mutate(
            'MarkBeaconPeopleSeen',
            'MarkBeaconPeopleSeen(beaconId:"${room.id}",readThroughAt:"2020-01-01T00:00:00Z"){ seenAt }',
          ),
        ),
        at(people),
      );
      final update = await member.apply(updateSeen, request(room.id));
      for (final v in [
        editor,
        await actor(api, room.author),
        await actor(api, steward),
        member,
      ]) {
        final app = jsonRows(
          await v.graph(
            'beaconUpdateSeenBy',
            'beaconUpdateSeenBy(id:"${room.id}"){ userId seenAt }',
          ),
        );
        expect(
          app,
          v == member ? isEmpty : contains(containsPair('userId', member.id)),
        );
        if (v != member) {
          final own = app.singleWhere((r) => r['userId'] == member.id);
          expect(at(own), at(update));
        }
        expect((await v.read(updateReaders, request(room.id)))['items'], app);
      }
      final outside = await actor(api, await room.invite(member: false));
      await outside.refused(updateSeen, request(room.id));
      final readers = jsonRows(
        await editor.graph(
          'beaconUpdateSeenBy',
          'beaconUpdateSeenBy(id:"${room.id}"){ userId }',
        ),
      ).map((r) => r['userId']);
      expect(readers, contains(member.id));
      expect(readers, isNot(contains(outside.id)));
    },
  );
});
