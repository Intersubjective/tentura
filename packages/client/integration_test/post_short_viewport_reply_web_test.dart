import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/features/beacon_threads/room_cubit_fakes.dart';
import '../test/features/beacon_threads/support/post_collage_fixture.dart';
import '../test/features/post_view/post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import '../test/features/post_view/support/post_viewport_expectations.dart';

Future<void> _openPost(
  WidgetTester tester,
  Size viewport,
  String body,
) async {
  resizePostViewport(tester, viewport);
  addTearDown(tester.view.resetPhysicalSize);
  // Use the production Post screen and room; only the data source is a fixture.
  await pumpPostChatScreen(
    tester,
    facts: FakeBeaconFactCardRepository(),
    messages: [
      collagePostMessage(1).copyWith(
        id: postChatHarnessRootId,
        beaconId: postChatHarnessId,
        body: body,
      ),
    ],
    locale: const Locale('ru'),
    size: null,
  );
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shortening the browser viewport keeps the focused reply draft', (
    tester,
  ) async {
    await _openPost(tester, phonePostViewport, postForKeyboardResizeBody);
    await expectDraftSurvivesViewportResize(tester);
  });

  testWidgets(
    'touch scrolling reveals the end of the Post above the reply field',
    (
      tester,
    ) async {
      await _openPost(tester, shortPostViewport, postWithPhotoBody);
      await expectPostReadableWithReplyVisible(tester);
    },
  );
}
