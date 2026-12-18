import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import 'constellation_reference_fixture.dart';

/// The two contacts are one short horizontal pan apart, so a phone can
/// actually tap the second marker while inspecting the first. Keep Ego below
/// them, in reach above the peek sheet. Positions arrive via the Field query.
Future<void> withInspectionMap(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit) check, {
  Size size = kPhoneSurface,
  bool reduceMotion = false,
}) async {
  final phone = size == kPhoneSurface;
  if (phone) await usePhoneSurface(tester);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final now = DateTime.utc(2026, 12, 1);
  final field = constellationFieldWire(
    now: now,
    viewerId: kRefEgo.id,
    contacts: const {'am': 'Anna', 'in': 'Ivan'},
    phantoms: const [],
    anchors: [
      for (final (id, x, y) in [
        (kRefEgo.id, 0.0, 0.0),
        ('am', 0.0, -1.1),
        ('in', 0.8, -1.1),
      ])
        {
          '__typename': 'v2_ConstellationAnchor',
          'targetKind': 'PERSON',
          'targetId': id,
          'xUnits': x,
          'yUnits': y,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': now.toIso8601String(),
        },
    ],
  );
  await withRemoteWire({'ConstellationFieldFetch': field}, [], (remote) async {
    final store = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: kRefEgo.id,
    );
    final cubit = store.createCubit(viewer: kRefEgo);
    await cubit.load().timeout(const Duration(seconds: 4));
    expect(cubit.state.loadError, isNull);
    await pumpConstellationBody(
      tester,
      cubit,
      size: size,
      locale: Locale(phone ? 'ru' : 'en'),
      disableAnimations: reduceMotion,
      // The reference harness supplies a fixed MediaQuery. Let the actual
      // view's keyboard insets reach the Scaffold without losing motion prefs.
      wrapBody: (body) => MediaQuery.fromView(
        view: tester.view,
        child: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion),
            child: body,
          ),
        ),
      ),
    );
    try {
      await tester.pumpAndSettle();
      final graph = cubit.graphController;
      graph.zoomBy((phone ? 0.68 : 1.0) / graph.cameraScale);
      await tester.pumpAndSettle();
      await check(cubit);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}
