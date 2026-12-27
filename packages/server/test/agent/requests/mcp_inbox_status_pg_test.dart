@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../support/forward_contact_probe.dart';
import '../../../../client/test/support/forward_removal_contract.dart';
import '../../support/forward_removal_harness.dart' show unknownDecision;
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
    group('a removal through MCP', () {
      late FactRoom room;
      late KnowledgeViewer v;
      late String edge;

      setUp(() async {
        v = await actor(
          fixture(),
          await PeopleReadPgFixture(fixture()).createUser('Neighbour'),
        );
        room = await v.forwarded();
        edge =
            (await fixture().oauth.query(
                  'SELECT id FROM public.beacon_forward_edge '
                  'WHERE beacon_id=@b AND recipient_id=@u',
                  {'b': room.id, 'u': v.id},
                )).single.single!
                as String;
      });

      /// What [tool] is given to act on [id].
      JsonObject on(RemovalTool tool, Object? id) => {tool.argument: id};

      Future<ContactState> contact() =>
          readContact(fixture().oauth.writer, edge);

      /// Everything a refused or replayed call must leave as it is.
      Future<Object> state() async => [
        for (final table in [
          'inbox_item',
          'beacon_forward_edge',
          'notification_outbox',
        ])
          await v.rows(table),
      ];

      /// The Activity rows and the pinned cards of the Request, as the app
      /// reads them.
      Future<int> cards() async {
        final feed =
            (await v.graph(
                  'attentionFeed',
                  'attentionFeed(view:"all", surface:"activity", limit:100) '
                      '{ page { items { beaconId } } }',
                ))!
                as JsonObject;
        final offers =
            (await v.graph(
                  'activityOffers',
                  'activityOffers(limit:100) { items { beaconId } }',
                ))!
                as JsonObject;
        return [
          ...items(feed['page']! as JsonObject),
          ...items(offers),
        ].where((row) => row['beaconId'] == room.id).length;
      }

      Future<String> removed({String? note}) async {
        final result = await v.apply(setStatus, {
          ...changeStatus(room.id, 'rejected'),
          'private_note': ?note,
        });
        expect(result[RemovalTools.decision], isA<String>());
        return result[RemovalTools.decision]! as String;
      }

      test('keeps the private note, leaves no Activity row and is changed '
          'and taken back by its identity', () async {
        expect(await cards(), 1);

        final id = await removed(note: 'Too far away');
        expect(id, isNotEmpty);
        expect((await contact()).outcome, outcomeRemoved);
        expect((await v.inboxRow(room.id))['status'], 'rejected');
        expect((await v.inboxRow(room.id))['privateNote'], 'Too far away');
        expect(await cards(), 0);

        final upgraded = await v.apply(
          RemovalTools.upgrade.tool,
          on(RemovalTools.upgrade, id),
        );
        expect(upgraded[RemovalTools.decision], id);
        expect((await contact()).outcome, outcomeNotForMe);
        expect(await cards(), 0);

        await v.apply(RemovalTools.undo.tool, on(RemovalTools.undo, id));
        expect((await v.inboxRow(room.id))['status'], 'needsMe');
        expect((await contact()).outcome, isNull);
        expect((await contact()).resolvedAt, isNull);
        expect(await cards(), 1);
      });

      test('can say «Not for me» in one step', () async {
        final result = await v.apply(
          RemovalTools.notForMe.tool,
          {RemovalTools.notForMe.argument: room.id},
        );

        expect((await contact()).outcome, outcomeNotForMe);
        expect((await v.inboxRow(room.id))['status'], 'rejected');
        expect(await cards(), 0);
        await v.apply(
          RemovalTools.undo.tool,
          on(RemovalTools.undo, result[RemovalTools.decision]),
        );
        expect((await v.inboxRow(room.id))['status'], 'needsMe');
        expect((await contact()).outcome, isNull);
      });

      test('is the same decision the app makes, so either can take back the '
          "other's", () async {
        final byMcp = await removed();
        final again =
            (await v.mutate(
                  RemovalWire.remove.operation,
                  RemovalWire.field(RemovalWire.remove, room.id),
                ))!
                as JsonObject;
        expect(again[RemovalWire.applied], isTrue);
        expect(again[RemovalWire.decision], byMcp);
        final undone =
            (await v.mutate(
                  RemovalWire.undo.operation,
                  RemovalWire.field(RemovalWire.undo, byMcp),
                ))!
                as JsonObject;
        expect(undone[RemovalWire.applied], isTrue);
        expect((await contact()).outcome, isNull);

        final byApp =
            (await v.mutate(
                  RemovalWire.notForMe.operation,
                  RemovalWire.field(RemovalWire.notForMe, room.id),
                ))!
                as JsonObject;
        await v.apply(
          RemovalTools.undo.tool,
          on(RemovalTools.undo, byApp[RemovalWire.decision]),
        );
        expect((await v.inboxRow(room.id))['status'], 'needsMe');
        expect((await contact()).outcome, isNull);
      });

      test('returned to unanswered withdraws its contact mark', () async {
        final id = await removed();
        await v.apply(RemovalTools.upgrade.tool, on(RemovalTools.upgrade, id));

        await v.apply(setStatus, changeStatus(room.id, 'needsMe'));

        expect((await v.inboxRow(room.id))['status'], 'needsMe');
        expect((await contact()).outcome, isNull);
        expect((await contact()).resolvedAt, isNull);
        expect(await cards(), 1);
      });

      test('overtaken by a newer decision is refused without '
          'changes', () async {
        final stale = await removed();
        await v.apply(RemovalTools.undo.tool, on(RemovalTools.undo, stale));
        final current = await removed();
        expect(current, isNot(stale));
        final before = await state();

        await v.call(RemovalTools.upgrade.tool, {
          'operation_id': generateId('O'),
          ...on(RemovalTools.upgrade, stale),
        });
        await v.call(RemovalTools.undo.tool, {
          'operation_id': generateId('O'),
          ...on(RemovalTools.undo, stale),
        });
        expect(await state(), before);

        await v.apply(setStatus, changeStatus(room.id, 'watching'));
        final watching = await state();
        await v.refused(
          RemovalTools.upgrade.tool,
          on(RemovalTools.upgrade, current),
        );
        await v.refused(RemovalTools.undo.tool, on(RemovalTools.undo, current));
        expect(await state(), watching);
      });

      test('is out of reach of the sender, who learns nothing from its '
          'identity', () async {
        final id = await removed();
        final sender = await actor(fixture(), room.author);
        final before = await state();
        for (final each in [RemovalTools.upgrade, RemovalTools.undo]) {
          expect(
            await sender.refused(each.tool, on(each, id)),
            await sender.refused(each.tool, on(each, unknownDecision(id))),
          );
        }
        expect(await state(), before);
        await v.apply(RemovalTools.undo.tool, on(RemovalTools.undo, id));
      });

      test('repeated under one operation id answers the first result and does '
          'nothing again', () async {
        final remove = {
          'operation_id': generateId('O'),
          ...changeStatus(room.id, 'rejected'),
        };
        final first = await v.read(setStatus, remove);
        final id = first[RemovalTools.decision];
        expect(id, isA<String>());
        final upgrade = {
          'operation_id': generateId('O'),
          ...on(RemovalTools.upgrade, id),
        };
        final upgraded = await v.read(RemovalTools.upgrade.tool, upgrade);
        final undo = {
          'operation_id': generateId('O'),
          ...on(RemovalTools.undo, id),
        };
        final undone = await v.read(RemovalTools.undo.tool, undo);
        final after = await state();

        expect(await v.read(setStatus, remove), first);
        expect(await v.read(RemovalTools.upgrade.tool, upgrade), upgraded);
        expect(await v.read(RemovalTools.undo.tool, undo), undone);

        expect(await state(), after);
        expect((await contact()).outcome, isNull);
      });
    });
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
