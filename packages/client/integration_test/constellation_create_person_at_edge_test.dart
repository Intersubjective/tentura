import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/data/repository/app_update_repository.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/constellation/domain/constellation_layout.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_create_entry.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'support/add_person_sheet_controls.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the Field adds and reloads people at the edge of the map', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(
      runId: uniqueRunId('person-at-edge'),
    );
    await _checkUpdateFloor(tester, fixture.authorEmail);
    await openConstellation(tester);
    expect(kQaIntegrationTestMode, isTrue);
    expect(const bool.hasEnvironment('QA_PHANTOMS_ENABLED'), isFalse);

    final field = find.byType(ConstellationBody);
    final l10n = L10n.of(tester.element(field))!;
    final hint = find.byKey(const Key('constellation.field_hold_hint'));
    if (finderHasMatch(hint)) {
      await tapAndSettle(
        tester,
        find.descendant(of: hint, matching: find.text(l10n.buttonOk)),
      );
    }
    final cubit = readConstellationCubit(tester);
    await pumpUntil(
      tester,
      () => cubit.fieldInitialFrameCompletedForTest,
      label: 'the Field camera has framed the map',
    );

    // The control also proves the standard QA build loads and presents
    // placeholders without a separate dart-define.
    await _addFromMap(tester, l10n, name: 'Interior neighbour', x: 39.5);
    await reloadConstellation(tester);
    final people = cubit.state.field!.phantoms;
    final interior = people.singleWhere(
      (person) => person.displayName == 'Interior neighbour',
    );
    final marker = find.descendant(
      of: find.byKey(ValueKey('fh:${interior.id}')),
      matching: find.byKey(const Key('constellation.phantom.ghost_badge')),
    );
    final graph = cubit.graphController;
    graph.jumpToPosition(graph.getPositionOrNullForId('fh:${interior.id}')!);
    await pumpUntilVisible(tester, marker);
    final idsBefore = people.map((p) => p.id).toSet();

    const name = 'Neighbour at the edge';
    await _addFromMap(tester, l10n, name: name, x: 40);

    await reloadConstellation(tester);
    final reloaded = readConstellationCubit(tester).state;
    final created = reloaded.field!.phantoms
        .where((person) => !idsBefore.contains(person.id))
        .toList();
    expect(created.map((person) => person.displayName), [name]);
    final pin = reloaded.confirmedProjection!.anchors.singleWhere(
      (anchor) =>
          anchor.target == ConstellationAnchorPhantomTarget(created.single.id),
    );
    expect((pin.position.xUnits, pin.position.yUnits), (40.0, 1.25));
  });
}

Future<void> _addFromMap(
  WidgetTester tester,
  L10n l10n, {
  required String name,
  required double x,
}) async {
  final field = find.byType(ConstellationBody);
  final context = tester.element(field);
  final point = constellationV1AnchorToPoint(
    ConstellationAnchorPosition(
      xUnits: x,
      yUnits: 1.25,
      coordinateSpaceVersion: 1,
    ),
  );
  // Use the Field's production canvas menu with an exact scene coordinate.
  // Pointer pixels depend on browser zoom, device pixel ratio and map framing.
  unawaited(
    showConstellationCreateMenu(
      context,
      cubit: readConstellationCubit(tester),
      composer: maybeConstellationComposer(context)!,
      globalPosition: tester.getCenter(field),
      scenePosition: Offset(point.x, point.y),
    ),
  );

  final add = find.descendant(
    of: find.byWidgetPredicate((widget) => widget is PopupMenuItem<Object?>),
    matching: find.text(l10n.personCreateCanvasAction),
  );
  await pumpUntilVisible(tester, add);
  await tapAndSettle(tester, add);
  final input = find.byWidgetPredicate(
    (widget) =>
        widget is TextField &&
        widget.decoration?.labelText == l10n.personCreateName,
  );
  await pumpUntilVisible(tester, input);
  final locale = Localizations.localeOf(context).languageCode;
  final save = addPersonAction(locale);
  expect(save, findsOneWidget);
  await tester.enterText(input, name);
  await tester.pump();
  final nameEditor = find.descendant(
    of: input,
    matching: find.byType(EditableText),
  );
  final nameFocus = tester.widget<EditableText>(nameEditor).focusNode;
  expect(nameFocus.hasFocus, isTrue);
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pump();
  await pumpUntil(
    tester,
    () =>
        !finderHasMatch(input) ||
        find.text(l10n.personCreateCheckField).evaluate().isNotEmpty ||
        find.text(l10n.errorGenericAction).evaluate().isNotEmpty,
    label: 'saving $name at ($x, 1.25) leaves the form or displays an error',
    timeout: const Duration(seconds: 6),
  );
  expect(input, findsNothing, reason: 'Saving at ($x, 1.25) must succeed.');
  final heading = personAddedHeading(locale, name);
  expect(heading.hitTestable(), findsOneWidget);
  expect(nameFocus.hasFocus, isFalse);
  expect(Focus.maybeOf(tester.element(heading))?.hasPrimaryFocus, isTrue);
  final semantics = tester.getSemantics(heading).getSemanticsData();
  expect(semantics.label, contains(name));
  expect(semantics.flagsCollection.isLiveRegion, isTrue);
  expect(copyPersonInvite(locale), findsOneWidget);
  expect(sharePersonInvite(locale), findsOneWidget);
  final skip = skipPersonInvite(locale);
  await tapAndSettle(tester, skip);
  expect(heading, findsNothing);
}

Future<void> _checkUpdateFloor(WidgetTester tester, String email) async {
  final remote = GetIt.I<RemoteApiService>();
  final repository = AppUpdateRepository(remote);
  final advertisedFloor = repository.minClientVersionStream.first;
  final below = _InstalledVersion(Future.value('0.0.0'));
  final equal = _InstalledVersion(advertisedFloor);
  final belowUpdate = AppUpdateCubit(
    appUpdateRepository: repository,
    platformRepository: below,
  );
  final equalUpdate = AppUpdateCubit(
    appUpdateRepository: repository,
    platformRepository: equal,
  );
  addTearDown(belowUpdate.dispose);
  addTearDown(equalUpdate.dispose);

  await loginAs(tester, email);
  const timeout = Duration(seconds: 12);
  await remote.realtimeTransportStatus
      .firstWhere(
        (status) => status.phase == RealtimeTransportPhase.authenticated,
      )
      .timeout(timeout);
  remote.webSocketSend(jsonEncode({'type': 'ping'}));
  final floor = await advertisedFloor.timeout(timeout);
  final version = Version.parse(
    floor.trim().replaceFirst(RegExp(r'^[vV]'), ''),
  );
  expect(
    (version.major, version.minor, version.patch),
    isNot((0, 0, 0)),
    reason:
        'The server must advertise a positive floor to exercise the prompt.',
  );
  // Both platform probes must be called by the production version handler.
  await Future.wait([
    below.checked.future,
    equal.checked.future,
  ]).timeout(timeout);
  await tester.pump();
  expect(belowUpdate.state.updateAvailable, isTrue);
  expect(belowUpdate.state.minVersion, floor);
  expect(equalUpdate.state.updateAvailable, isFalse);
}

class _InstalledVersion extends Fake implements PlatformRepositoryPort {
  _InstalledVersion(this.version);

  final Future<String> version;
  final checked = Completer<void>();

  @override
  Future<String> getAppVersion() async {
    final installed = await version;
    if (!checked.isCompleted) checked.complete();
    return installed;
  }
}
