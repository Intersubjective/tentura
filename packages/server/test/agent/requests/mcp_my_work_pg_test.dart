@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import 'mcp_activity_fixture.dart';
import 'mcp_request_lifecycle_fixture.dart'
    show
        BeaconStatus,
        knowledgeHasuraSkipReason,
        myWorkQuery,
        startKnowledgeHasura;

Future<void> _archive(KnowledgeViewer viewer, String request) =>
    viewer.mcp.oauth.query(
      '''
INSERT INTO public.beacon_archived (user_id, beacon_id, archived_at)
VALUES (@user, @id, now())
''',
      {'user': viewer.id, 'id': request},
    );

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('activity_work', (fixture) {
    test(
      'the active and archived lists hold the same Requests as the app’s My Work',
      () async {
        final api = fixture();
        final room = await PlanRoom.create(api);
        final viewer = await room.viewer(room.helper);
        Future<String> own({
          bool post = false,
          bool draft = false,
          BeaconStatus? status,
        }) async => (await FactRoom.create(
          api,
          owner: viewer.id,
          post: post,
          draft: draft,
          status: status,
        )).id;
        final open = await own();
        final draft = await own(draft: true);
        final closed = await own(status: BeaconStatus.closed);
        final deleted = await own(status: BeaconStatus.deleted);
        final post = await own(post: true);
        final archivedOwn = await own();
        // An offer the author has not answered yet, and one the viewer hid.
        final offered = await FactRoom.create(api);
        final archivedOffer = await FactRoom.create(api);
        for (final request in [offered, archivedOffer]) {
          await request.invite(member: false, user: viewer.id);
          await getIt<HelpOfferCase>().offerHelp(
            beaconId: request.id,
            userId: viewer.id,
            message: 'Count me in',
          );
        }
        for (final id in [archivedOwn, archivedOffer.id]) {
          await _archive(viewer, id);
        }
        // Shared with the viewer, who has not offered help.
        final forwarded = await FactRoom.create(api);
        await forwarded.invite(member: false, user: viewer.id);

        // The queries the client hydrates My Work from, under the same JWT.
        final graph = await startKnowledgeHasura(api);
        Iterable<Object?> nested(Object? rows) =>
            jsonRows(rows).map((r) => (r['beacon']! as JsonObject)['id']);
        final live = await viewer.graph(
          'liveObligationBeacons',
          'liveObligationBeacons',
        );
        final init = await graph(
          viewer,
          myWorkQuery('MyWorkInit'),
          variables: {'userId': viewer.id, 'obligationBeaconIds': live},
        );
        final active = {
          ...jsonRows(init['authoredNonArchived']).map((r) => r['id']),
          ...nested(init['helpOfferedNonArchived']),
          ...jsonRows(init['obligationBeacons']).map((r) => r['id']),
        };
        final hidden = await graph(
          viewer,
          myWorkQuery('MyWorkArchived'),
          variables: {'userId': viewer.id},
        );
        final archived = {
          ...nested(hidden['archivedRows']),
          ...nested(hidden['helpOfferedArchived']),
        };
        // The scenario really exercises each eligibility rule in the app.
        expect(active, {room.id, open, draft, closed, offered.id});
        expect(archived, {archivedOwn, archivedOffer.id});

        final work = ids(await viewer.read(workTool));
        expect(work, unorderedEquals(active));
        for (final id in [deleted, post, forwarded.id]) {
          expect(work, isNot(contains(id)));
        }
        expect(
          ids(await viewer.read(workTool, {'archived': true})),
          unorderedEquals(archived),
        );
      },
      skip: noHasura,
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'each Request carries the app’s unseen count, live obligations and latest event',
      () async {
        final room = await PlanRoom.create(fixture());
        final viewer = await room.viewer(room.helper);
        final own = await FactRoom.create(room.api, owner: viewer.id);
        final archive = await FactRoom.create(room.api, owner: viewer.id);
        await FactRoom.create(room.api, owner: viewer.id, post: true);
        await _archive(viewer, archive.id);
        final fact = await FactRoom(
          room.api,
          room.id,
          room.author,
        ).pin('Use the side entrance');
        final expected = [room.id, own.id];
        final app = jsonRows(
          await viewer.graph('myWorkAttention', '''
      myWorkAttention(beaconIds: ${jsonEncode(expected)}) {
        beaconId unseenCount liveObligations { $receiptFields }
      }
    '''),
        );
        final events = jsonRows(
          await viewer.graph('myWorkLastActivityEvent', '''
      myWorkLastActivityEvent(beaconIds: ${jsonEncode(expected)}) {
        beaconId type createdAt
      }
    '''),
        );
        final work = await viewer.read(workTool);
        expect(ids(work), unorderedEquals(expected));
        expect(ids(await viewer.read(workTool, {'archived': true})), [
          archive.id,
        ]);
        for (final row in items(work)) {
          final id = row['id']! as String;
          final mine = id == own.id;
          expect(
            row['title'],
            readText(
              mine ? 'Orchard $id' : 'Move the community desk',
              by: mine ? 'self' : 'other',
            ),
          );
          expect(
            row['status'],
            (await viewer.read(stateTool, {'request_id': id}))['status'],
          );
          // The app leaves out a Request with nothing unseen and nothing owed.
          final summary = app.where((r) => r['beaconId'] == id).singleOrNull;
          expect(row['unseenCount'], summary?['unseenCount'] ?? 0);
          final live = jsonRows(summary?['liveObligations'] ?? <JsonObject>[]);
          expect(live.map(receiptKind), hasLength(mine ? 0 : 2));
          expect(
            jsonRows(row['obligations']),
            unorderedEquals([
              for (final receipt in live)
                allOf(
                  containsPair('kind', receiptKind(receipt)),
                  containsPair('target', receiptTarget(receipt)),
                ),
            ]),
          );
          expect(row, contains('lastEvent'));
          if (mine) {
            expect(row['lastEvent'], isNull);
          } else {
            final latest = events.singleWhere((r) => r['beaconId'] == id);
            expect(
              row['lastEvent'],
              allOf(
                containsPair('type', 'factPinned'),
                containsPair('createdAt', latest['createdAt']),
                containsPair('target', destination(id, 'fact', fact)),
              ),
            );
          }
        }
      },
    );

    test('an unaccepted active offer already belongs to My Work', () async {
      final offer = await AdmissionOffer.create(fixture(), foreign: true);
      final helper = await reader(fixture(), offer.helper);
      expect(ids(await helper.read(workTool)), [offer.id]);
    });
  });
}
