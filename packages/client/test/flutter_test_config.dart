import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:tentura/app/router/unknown_hash_route_notice.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/domain/util/display_name_prompt.dart';
import 'package:tentura/features/beacon_threads/data/service/beacon_room_composer_draft_store.dart';
import 'package:tentura/features/constellation/ui/util/constellation_forward_tree_request.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_topo_backdrop.dart';

/// Per-test timeout for `testWidgets` in this package.
///
/// `testWidgets` passes the binding's `defaultTestTimeout` (10 min) to
/// package:test explicitly, so `flutter test --timeout` and `dart_test.yaml`
/// never reach widget tests. A widget test that awaits a future which cannot
/// complete under fake async then hangs for 10 minutes per test, or until the
/// wrapper's whole-run timeout kills the suite with no hint of which test hung.
/// Two minutes is far above any widget test here (the slowest whole file runs
/// in under two minutes); a test that needs longer passes its own `timeout:`.
const kWidgetTestTimeout = Timeout(Duration(minutes: 2));

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  PackageInfo.setMockInitialValues(
    appName: 'Tentura',
    packageName: 'tentura',
    version: '0.0.0',
    buildNumber: '0',
    buildSignature: '',
  );
  if (binding is AutomatedTestWidgetsFlutterBinding) {
    binding.defaultTestTimeout = kWidgetTestTimeout;
  }
  // The Field's topographic backdrop (#1022) stays out of widget tests so
  // golden and layout tests are undisturbed; its own test turns it on.
  ConstellationFieldTopoBackdrop.enabled = false;
  // The forward-tree entry request is a process-wide one-shot (#774 31ve.6):
  // a test that schedules it and never mounts the Field would leave it pending
  // for the next Field test in the same bundle isolate, which then draws the
  // overlay and rebuilds every node tile.
  tearDown(() {
    // Pumping App localizes the process-wide placeholder. A later test in
    // this bundle may render a profile without rebuilding App first.
    setNewMemberDisplayNameLabel(kNewMemberDisplayName);
    ConstellationForwardTreeRequest.instance.take();
    UnknownHashRouteNotice.instance.resetForTest();
    if (GetIt.I.isRegistered<UnsavedChangesGuardPort>()) {
      GetIt.I<UnsavedChangesGuardPort>().resetForTest();
    }
    resetBeaconRoomComposerDraftStoreForTest();
  });
  await testMain();
}
