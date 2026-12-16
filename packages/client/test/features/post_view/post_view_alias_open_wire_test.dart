import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_unavailable_body.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/post_view/data/repository/beacon_kind_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../beacon_threads/support/post_root_presentation_matcher.dart';
import 'support/post_screen_harness.dart';

const _postId = 'Bpostaliaswire1';

void main() {
  test('PostViewRoute path param feeds BeaconKindFetch on the wire', () async {
    final route = PostViewRoute(id: _postId);
    expect(route.rawPathParams['id'], _postId);

    final sent = <WireSent>[];
    await withRemoteWire(
      {
        'BeaconKindFetch': {
          '__typename': 'query_root',
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _postId,
            'kind': 1,
          },
        },
      },
      sent,
      (remote) async {
        await remote.setSessionAuth();
        final repo = BeaconKindRepository(remote);
        await repo.fetchKind(route.rawPathParams['id']! as String);
      },
    );

    expect(
      sent
          .where((w) => w.operationName == 'BeaconKindFetch')
          .map((w) => w.variables['id']),
      contains(_postId),
    );
    expect(sent.map((w) => w.variables['id']), isNot(contains(':id')));
  });

  testWidgets(
    'a Post link can retry an unavailable fetch and display the Post',
    (tester) async {
      const locale = Locale('en');
      const authorName = 'Author from the wire';
      final route = PostViewRoute(id: _postId);
      final routeId = route.rawPathParams['id']! as String;
      final sent = <WireSent>[];
      final now = postFixtureCreatedAt.add(const Duration(hours: 1));
      var readable = false;

      await tester.runAsync(() async {
        await withRemoteWire(
          const {},
          sent,
          (remote) async {
            final realtime = TestRealtimeSyncPort();
            final repository = BeaconRepository(remote, realtime);
            addTearDown(realtime.dispose);
            addTearDown(repository.dispose);
            await pumpPostScreen(
              tester,
              id: routeId,
              beacon: fixturePost(),
              viewer: postFixtureReader,
              locale: locale,
              surface: const Size(390, 844),
              clock: () => now,
              wireRepository: repository,
              expectRoom: false,
            );
            expect(
              tester.widget<PostViewScreen>(find.byType(PostViewScreen)).id,
              _postId,
            );
            final unavailable = find.byType(BeaconUnavailableBody);
            expect(unavailable, findsOneWidget);
            expect(
              find.descendant(
                of: unavailable,
                matching: find.text('Post unavailable'),
              ),
              findsOneWidget,
            );
            expect(find.byType(AppBar), findsNothing);
            expect(sent.map((call) => call.variables['id']), [_postId]);

            readable = true;
            await tester.tap(find.text(lookupL10n(locale).myWorkRetry));
            for (
              var i = 0;
              i < 50 && find.byType(PostRootPinCard).evaluate().isEmpty;
              i++
            ) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump(const Duration(milliseconds: 20));
            }
            await tester.pumpAndSettle();
            expect(sent.map((call) => call.variables['id']), [
              _postId,
              _postId,
            ]);
            expect(unavailable, findsNothing);
            final root = find.byType(PostRootPinCard);
            expect(root, findsOneWidget);
            expect(
              find.descendant(of: root, matching: find.text(authorName)),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.text('Post'),
              ),
              findsOneWidget,
            );
            expect(find.byType(TenturaLifetimePill), findsOneWidget);
            expect(tester.widget(root), hasPostRootPresentation('page'));
          },
          responseFor: (call) async {
            expect(call.operationName, 'BeaconFetchById');
            return {
              '__typename': 'query_root',
              'beacon_by_pk': readable
                  ? readablePostWire(
                      authorName,
                      id: _postId,
                      expiresAt: now.add(const Duration(hours: 4)),
                    )
                  : null,
              'blocked_request_author': <Object>[],
            };
          },
        ).timeout(const Duration(seconds: 15));
      });
    },
  );
}
