@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../attention/mcp_reconcile_fixture.dart';

Future<void> main() async {
  const agreement =
      'paged and single status agree with the app and omit active offers and other users';
  const quietDecisions =
      'watch, return and privately reject a forwarded Request without notifying either sender';
  final skip = await inboxEvidenceSkipReason([agreement, quietDecisions]);
  await registerGrantTests('personal_inbox', (fixture) {
    test(
      agreement,
      () async {
        final offer = await AdmissionOffer.create(fixture());
        final v = await actor(fixture(), offer.helper);
        final other = await actor(fixture(), offer.author);
        await other.forwarded();
        final expected = <String, List<String>>{};
        for (final (i, status) in statuses.indexed) {
          expected[status] = [
            for (var j = 0; j < 2; j++) (await v.forwarded(status: i)).id,
          ];
        }
        final graph = await startKnowledgeHasura(fixture());
        final app = await appInbox(graph, v);
        for (final (i, status) in statuses.indexed) {
          final ids = expected[status]!;
          if (i == 1 || i == 2) {
            expect(
              app
                  .where((r) => r['status'] == i && r['beacon_id'] != offer.id)
                  .map((r) => r['beacon_id']),
              unorderedEquals(ids),
            );
          }
          // Named here so that the inventory can cite this suite for the tool.
          final first = await v.read('tentura_inbox', {
            'status': status,
            'limit': 1,
          });
          expect(first['nextCursor'], isNotEmpty);
          final last = await v.read(inbox, {
            'status': status,
            'limit': 1,
            'cursor': first['nextCursor'],
          });
          expect(last['nextCursor'], isNull);
          final page = [items(first).single, items(last).single];
          expect(page.map((r) => r['requestId']), unorderedEquals(ids));
          for (final row in page) {
            expect(row['status'], status);
            expect(
              (await v.inboxRow(row['requestId']! as String))['status'],
              status,
            );
          }
        }
        expect(
          await v.call(inbox, request(offer.id)).then(denial),
          await v.call(inbox, request(generateId('B'))).then(denial),
        );
      },
      skip: skip,
    );
    test(
      quietDecisions,
      () async {
        final room = await FactRoom.create(fixture());
        final forwarder = await room.invite();
        final v = await actor(
          fixture(),
          await PeopleReadPgFixture(fixture()).createUser('Neighbour'),
        );
        await fixture().oauth.query(
          'INSERT INTO public.beacon_forward_edge (beacon_id,sender_id,recipient_id) VALUES (@b,@f,@u)',
          {'b': room.id, 'f': forwarder, 'u': v.id},
        );
        final graph = await startKnowledgeHasura(fixture());
        final author = await actor(fixture(), room.author);
        final sender = await actor(fixture(), forwarder);
        final before = [
          await author.allHistory(room.id),
          await sender.allHistory(room.id),
        ];
        expect((await v.inboxRow(room.id))['status'], 'needsMe');
        const note = 'Private scheduling conflict';
        for (final i in [1, 0, 2]) {
          await v.apply(setStatus, {
            ...changeStatus(room.id, statuses[i]),
            if (i == 2) 'private_note': note,
          });
          expect((await v.inboxRow(room.id))['status'], statuses[i]);
          expect((await appInbox(graph, v, room: room.id)).single['status'], i);
        }
        final row = (await appInbox(graph, v, room: room.id)).single;
        expect(row['private_note'], note);
        expect(row['rejection_message'], isEmpty);
        expect((await v.inboxRow(room.id))['privateNote'], note);
        for (final other in [author, sender]) {
          expect(
            (await appInbox(graph, other, room: room.id)).toString(),
            isNot(contains(note)),
          );
          expect(
            (await other.call(inbox, request(room.id))).body,
            isNot(contains(note)),
          );
        }
        expect([
          await author.allHistory(room.id),
          await sender.allHistory(room.id),
        ], before);
      },
      skip: skip,
    );
    test(
      'no inbox decision can create a row for a Post or an unforwarded Request',
      () async {
        final v = await actor(
          fixture(),
          await PeopleReadPgFixture(fixture()).createUser('Recipient'),
        );
        for (final post in [true, false]) {
          final room = await FactRoom.create(fixture(), post: post);
          for (final status in statuses.take(3)) {
            await v.refused(setStatus, changeStatus(room.id, status));
            expect(
              denial(await v.call(inbox, request(room.id))),
              denial(await v.call(inbox, request(generateId('B')))),
            );
            expect(items(await v.read(inbox, {'status': status})), isEmpty);
          }
        }
      },
    );
  });
}
