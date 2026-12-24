// Isolate composer checks from unrelated scrolling and reading-position cases.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/features/beacon_threads/data/service/beacon_room_composer_draft_store.dart';

import '../../test/features/beacon_view/beacon_view_screen_harness.dart';
import '../../test/features/beacon_view/request_tabs_scroll_scenario.dart';
import '../request_tabs_pinned_scroll_web_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(resetBeaconRoomComposerDraftStoreForTest);
  tearDown(resetBeaconRoomComposerDraftStoreForTest);
  tearDown(unregisterBeaconViewHarnessGetIt);
  requestBrowserKeyboardScenario();
  if (!const bool.fromEnvironment('REQUIRE_ANDROID_IME')) {
    requestComposerPhoneScenario();
  }
}
