// Rating a range poll in Chrome on a phone with semantics on: browser touch
// input rates by tap and drag, scrolls the chat from the bar, and leaves
// the composer able to receive browser keystrokes.
//
// ./scripts/run_client_integration_web_local.sh \
//   integration_test/room_poll_range_bar_web_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import '../test/features/beacon_threads/support/poll_rating_bar.dart';
import 'support/e2e_test_helpers.dart';

Future<void> _touchPath(WidgetTester tester, List<Offset> path) async {
  final bounds = web.document
      .querySelector('flutter-view')!
      .getBoundingClientRect();
  // The host sends trusted touch input to the live page. No image is compared.
  final binding = IntegrationTestWidgetsFlutterBinding.instance;
  final previous = binding.shouldPropagateDevicePointerEvents;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    await binding
        .takeScreenshot(
          'room-poll-touch-path',
          {
            'points': [
              for (final point in path)
                {
                  'x': (bounds.left + point.dx).round(),
                  'y': (bounds.top + point.dy).round(),
                },
            ],
          },
        )
        .timeout(const Duration(seconds: 10));
    await pumpSettleBounded(tester);
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Chrome: rating by touch leaves the composer usable', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      if (web.window.innerWidth != 375 || web.window.innerHeight != 667) {
        await tester.pumpWidget(const SizedBox.shrink());
        await binding
            .takeScreenshot('request-phone-viewport', {
              'width': 375,
              'height': 667,
            })
            .timeout(const Duration(seconds: 10));
        await tester.pump();
      }
      expect(web.window.innerWidth, 375);
      expect(web.window.innerHeight, 667);
      await launchApp(app.main);
      final fixture = await bootstrapFixture(runId: uniqueRunId('poll-bar'));
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      final settings = GetIt.I<SettingsCubit>();
      final previous = settings.state.localePreference;
      await settings.setLocalePreference(kLocalePreferenceEn);
      addTearDown(() => settings.setLocalePreference(previous));
      final id = await createPublishedBeacon(
        title: uniqueRequestTitle('Rate the days'),
      );
      final threads = GetIt.I<BeaconThreadsCase>();
      for (var i = 0; i < 12; i++) {
        await threads.createMessage(beaconId: id, body: 'Note number $i');
      }
      await threads.createPoll(
        beaconId: id,
        question: 'How good is each day?',
        variants: ['Monday', 'Tuesday'],
        pollType: 'range',
      );
      await goToDeepLink(
        tester,
        '$kPathBeaconView/$id/thread/${RequestThread.generalId}',
      );
      Finder segment(String variant, int value) =>
          ratingSegment(variant, value, of: 'of');
      await pumpUntilVisible(tester, find.byType(RoomPollCard));
      await pumpSettleBounded(tester);
      expect(
        segment('Monday', 4),
        findsOneWidget,
        reason: 'the poll exposes five individually labelled rating segments',
      );
      await tester.ensureVisible(segment('Monday', 4));
      await pumpSettleBounded(tester);

      await _touchPath(tester, [tester.getCenter(segment('Monday', 4))]);
      expect(selectedRatings(tester, 'Monday', of: 'of'), [4]);

      await tester.ensureVisible(segment('Tuesday', 2));
      await pumpSettleBounded(tester);
      await _touchPath(tester, [
        tester.getCenter(segment('Tuesday', 2)),
        tester.getCenter(segment('Tuesday', 5)),
      ]);
      expect(selectedRatings(tester, 'Tuesday', of: 'of'), [5]);

      final start = tester.getCenter(segment('Monday', 2));
      await _touchPath(tester, [start, start + const Offset(0, 150)]);
      expect(
        tester.getCenter(segment('Monday', 2)).dy,
        greaterThan(start.dy + 50),
        reason: 'the chat scrolls when the drag starts on the bar',
      );
      expect(selectedRatings(tester, 'Monday', of: 'of'), [4]);

      final composer = find.byKey(TestIds.key(TestIds.roomMessageInput));
      await _touchPath(tester, [tester.getCenter(composer)]);
      final input = web.document.activeElement;
      expect(input?.tagName.toLowerCase(), isIn(['input', 'textarea']));
      await binding
          .takeScreenshot('type-discussion-draft')
          .timeout(
            const Duration(seconds: 10),
          );
      await pumpSettleBounded(tester);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: composer,
                matching: find.byType(EditableText),
                matchRoot: true,
              ),
            )
            .controller
            .text,
        '123',
      );
    } finally {
      semantics.dispose();
    }
  });
}
