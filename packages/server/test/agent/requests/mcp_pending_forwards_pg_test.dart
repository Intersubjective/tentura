@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';

import '../../support/post_pending_forward_pg_fixture.dart';
import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests('pending_forwards', (fixture) {
  group('Posts pending for saved people', () {
    test(
      'MCP pending Request deliveries omit a Post for the same person',
      () async {
        final api = fixture();
        final actor = await controlGrant(api, scopes: [readScope]);
        final share = await ForwardShare.create(api);
        final saved = await SavedForward.save(share);
        final post = await seedPendingPost(
          api.oauth.writer,
          owner: grantOwner,
          phantoms: [saved.phantom],
        );

        Future<JsonObject> read(String id) async => readToolOutput(
          await invokeControl(actor, pendingRead, {'request_id': id}),
        );
        final requestResult = await read(share.id);
        expect(requestResult['items'], [
          allOf(containsPair('id', saved.id), containsPair('state', 'pending')),
        ]);
        final postResult = await read(post);
        expect(
          postResult,
          allOf(
            containsPair('items', isEmpty),
            containsPair('nextCursor', isNull),
          ),
        );
      },
    );
  });

  for (final closed in [false, true]) {
    test(
      closed
          ? 'closed Requests show both placeholders as lapsed without a merge key'
          : 'an organizer sees the same pending and linked people as in the app, without invite links',
      () async {
        final api = fixture();
        final actor = await controlGrant(api, scopes: [readScope]);
        final share = await ForwardShare.create(api);
        final person = await SavedForward.save(share);
        final account = await SavedForward.save(share);
        await account.link();
        if (closed) {
          await getIt<ClosureCase>().close(
            authorId: grantOwner,
            beaconId: share.id,
          );
        }
        final expected = await appPending(share);
        expect(
          expected.map((r) => r['id']),
          unorderedEquals([person.id, account.id]),
        );
        expect(
          expected.map((r) => r['state']),
          unorderedEquals(
            closed ? ['lapsed', 'lapsed'] : ['pending', 'offered'],
          ),
        );
        if (closed) {
          expect(expected.map((r) => r['mergeId']), everyElement(isNull));
        }
        final before = await controlState(api);
        final results = await pendingItems(
          actor,
          share.id,
          privateValues: [person.code, account.code],
        );
        expectPendingRows(results, expected);
        expect(await controlState(api), before);
      },
    );
  }

  test(
    'a relay sees their own placeholder but not the organizer’s private delivery',
    () async {
      final api = fixture();
      final share = await ForwardShare.create(api);
      final private = await SavedForward.save(share);
      final relay = await share.recipient();
      await share.forward(relay);
      final own = await SavedForward.save(share, owner: relay);
      final viewer = await controlGrant(api, user: relay, scopes: [readScope]);
      final app = await appPending(share, jwt: await api.humanJwt(user: relay));
      expect(app.single['id'], own.id);
      final rows = await pendingItems(
        viewer,
        share.id,
        privateValues: [
          private.id,
          private.phantom,
          private.code,
          own.code,
        ],
      );
      expectPendingRows(rows, app);
    },
  );
});
