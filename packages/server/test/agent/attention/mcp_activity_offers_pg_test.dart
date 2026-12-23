@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../requests/mcp_activity_fixture.dart';

Future<void> main() => registerGrantTests('activity_offers', (fixture) {
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
  test(
    'For You preserves app order and preview counts until the recipient offers help',
    () async {
      final api = fixture();
      final people = PeopleReadPgFixture(api);
      final sender = await people.createUser('Sender');
      final viewer = await reader(api, await people.createUser('Recipient'));
      await people.voteFor(sender, viewer.id);
      await people.voteFor(viewer.id, sender);
      final requests = <String>[];
      for (var i = 0; i < 2; i++) {
        final room = await FactRoom.create(api, owner: sender);
        await share(sender, room.id, viewer.id);
        requests.add(room.id);
        // The forward is the offer itself; a later update is its preview.
        await getIt<CoordinationCase>().setBeaconStatus(
          beaconId: room.id,
          authorUserId: sender,
          status: BeaconStatus.enoughHelp.smallintValue,
        );
      }
      final app = items(
        (await viewer.graph('activityOffers', '''
      activityOffers { items { beaconId eventTotal eventUnseenCount eventsPreview { id $receiptFields } } }
    '''))!
            as JsonObject,
      );
      expect(app.map((r) => r['beaconId']), unorderedEquals(requests));
      final page = await viewer.read(offersTool);
      expect(ids(page), app.map((r) => r['beaconId']));
      for (final (index, row) in items(page).indexed) {
        final source = app[index];
        for (final key in ['eventTotal', 'eventUnseenCount']) {
          expect(row[key], source[key]);
        }
        final previews = jsonRows(row['eventsPreview']);
        final appPreviews = jsonRows(source['eventsPreview']);
        expect(appPreviews, isNotEmpty);
        expect(
          previews.map((e) => e['id']),
          appPreviews.map((e) => e['id']),
        );
        for (final (position, event) in previews.indexed) {
          expect(event['obligation'], false);
          expect(event['target'], receiptTarget(appPreviews[position]));
        }
      }
      expect(ids(await viewer.read(workTool)), isEmpty);
      await getIt<HelpOfferCase>().offerHelp(
        beaconId: requests.first,
        userId: viewer.id,
        message: 'Count me in',
      );
      expect(ids(await viewer.read(offersTool)), [requests.last]);
      expect(ids(await viewer.read(workTool)), [requests.first]);
    },
  );
});
