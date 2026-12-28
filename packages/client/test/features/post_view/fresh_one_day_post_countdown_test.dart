import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../inbox/posts_tab_wire_test_support.dart';
import 'support/post_screen_harness.dart';

void main() {
  // The server sets a full day at publication. The viewer already sees a
  // slightly shorter remainder by the time the first response is rendered.
  final publishedAt = postFixtureCreatedAt;
  final expiresAt = publishedAt.add(const Duration(hours: 24));
  final now = publishedAt.add(const Duration(minutes: 1));

  for (final (locale, label) in const [
    (Locale('en'), '1 d left'),
    (Locale('ru'), 'осталось 1 д'),
  ]) {
    for (final (viewport, size) in const [
      ('phone', kPhoneSurface),
      ('desktop', Size(1440, 900)),
    ]) {
      for (final isAuthor in [true, false]) {
        final role = isAuthor ? 'author' : 'recipient';
        final scenario = '$role, $locale, $viewport';
        testWidgets('Fresh 24-hour Post row shows $label ($scenario)', (
          tester,
        ) async {
          RelativeTimestampTicker.debugClock = () => now;
          addTearDown(() => RelativeTimestampTicker.debugClock = null);
          const excerpt = 'Meet at noon';
          await withPostsTab(
            tester,
            size: size,
            locale: locale,
            wire: PostsTabWire([
              myPostsWireRow(
                id: postFixtureId,
                excerpt: excerpt,
                lastActivityAt: publishedAt,
                isAuthor: isAuthor,
                expiresAt: expiresAt,
              ),
            ]),
            clock: () => now,
            fakeTime: true,
            body: (_) async =>
                _expectCountdown(tester, postRowWith(excerpt), label),
          );
        });

        testWidgets('Fresh 24-hour Post header shows $label ($scenario)', (
          tester,
        ) async {
          final viewer = isAuthor ? postFixtureAuthor : postFixtureReader;
          final sent = <WireSent>[];
          await tester.runAsync(() async {
            await withRemoteWire(
              {
                'BeaconFetchById': {
                  '__typename': 'query_root',
                  'beacon_by_pk': {
                    ...readablePostWire(
                      postFixtureAuthor.displayName,
                      expiresAt: expiresAt,
                    ),
                    'post_lifetime_hours': 24,
                  },
                  'blocked_request_author': <Object>[],
                },
              },
              sent,
              (remote) async {
                final realtime = TestRealtimeSyncPort();
                final repository = BeaconRepository(remote, realtime);
                addTearDown(realtime.dispose);
                addTearDown(repository.dispose);
                await pumpPostScreen(
                  tester,
                  beacon: fixturePost(),
                  viewer: viewer,
                  wireRepository: repository,
                  surface: size,
                  locale: locale,
                  clock: () => now,
                );
                await tester.pumpAndSettle();
                expect(sent.map((call) => call.operationName), [
                  'BeaconFetchById',
                ]);
                _expectCountdown(tester, find.byType(PostRootPinCard), label);
              },
              sessionSubject: viewer.id,
            ).timeout(const Duration(seconds: 15));
          });
        });
      }
    }
  }
}

void _expectCountdown(WidgetTester tester, Finder surface, String label) {
  expect(tester.takeException(), isNull);
  expect(surface, findsOneWidget);
  final countdown = find.descendant(
    of: surface,
    matching: find.text(label, findRichText: true),
  );
  final visibleCopy = tester
      .widgetList<RichText>(
        find.descendant(of: surface, matching: find.byType(RichText)),
      )
      .map((text) => text.text.toPlainText());
  expect(
    countdown.hitTestable(),
    findsOneWidget,
    reason: 'Rendered: $visibleCopy',
  );
  expect(
    tester.renderObject<RenderParagraph>(countdown).didExceedMaxLines,
    isFalse,
  );
}
