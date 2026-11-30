import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/data/model/constellation_anchor_position_input.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/phantoms/data/gql/_g/phantom_create.req.gql.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import 'e2e_test_helpers.dart';

const phantomBadgeKey = Key('constellation.phantom.ghost_badge');

Finder phantomMarker(String id) =>
    find.byKey(TestIds.key(TestIds.graphNode('fh:$id')));

Future<void> launchRussianPhone(WidgetTester tester, String email) async {
  await launchApp(app.main);
  await loginAs(tester, email);
  await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
  await pumpBounded(tester);
}

Future<void> openRussianPhoneField(WidgetTester tester) async {
  await openConstellation(tester);
  final field = find.byType(ConstellationBody);
  expect(Localizations.localeOf(tester.element(field)).languageCode, 'ru');
  expect(
    tester.view.physicalSize / tester.view.devicePixelRatio,
    const Size(375, 667),
  );
  final hint = find.byKey(const Key('constellation.field_hold_hint'));
  if (finderHasMatch(hint)) {
    await tapAndSettle(
      tester,
      find.descendant(of: hint, matching: find.text('Ок')),
    );
  }
}

Future<String> createPhonePlaceholder({
  required String email,
  required String name,
  double x = 1.25,
}) async {
  final result = await postGraphQlAsUser(
    email: email,
    restoreEmail: email,
    request: GPhantomCreateReq(
      (builder) => builder.vars
        ..name = name
        ..position.replace(
          anchorPositionToWire(
            ConstellationAnchorPosition(
              xUnits: x,
              yUnits: 1.25,
              coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
            ),
          ),
        ),
    ),
  );
  final data = result['data'];
  final id = data is Map<String, dynamic> ? data['phantomCreate'] : null;
  return id is String ? id : throw StateError('Missing placeholder ID');
}
