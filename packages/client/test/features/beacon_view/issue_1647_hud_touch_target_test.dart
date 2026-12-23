import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_action_button.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../../support/phone_surface.dart';
import '../../support/root_title_expectations.dart';
import 'beacon_view_screen_harness.dart';

BeaconViewState _outsiderState() {
  final base = beaconViewHarnessAuthorState();
  return base.copyWith(
    beacon: base.beacon.copyWith(accessLevel: BeaconAccessLevel.fromInt(2)),
    myProfile: const Profile(id: 'outsider-1647', displayName: 'Out'),
  );
}

Future<void> _pumpShowcase(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  useTitleTestViewport(tester, kPhoneSurface, textScale);
  await pumpBeaconViewHarness(
    tester,
    size: kPhoneSurface,
    beaconState: _outsiderState(),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: 'now',
    locale: locale,
    textScaler: TextScaler.linear(textScale),
  );
  await tester.pump(const Duration(seconds: 3));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      '#1647 RU showcase Offer help tap target is at least 48×48 at text scale $scale',
      (tester) async {
        await _pumpShowcase(
          tester,
          locale: const Locale('ru'),
          textScale: scale,
        );
        final l10n = lookupL10n(const Locale('ru'));
        final offer = find.widgetWithText(
          BeaconHudActionButton,
          l10n.labelOfferHelp,
        );
        expect(offer, findsOneWidget);
        final box = tester.getSize(offer);
        expect(box.width, greaterThanOrEqualTo(48));
        expect(box.height, greaterThanOrEqualTo(48));
        expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('#1647 EN showcase Offer help meets minimum touch target', (
    tester,
  ) async {
    await _pumpShowcase(tester);
    final l10n = lookupL10n(const Locale('en'));
    final offer = find.widgetWithText(
      BeaconHudActionButton,
      l10n.labelOfferHelp,
    );
    expect(offer, findsOneWidget);
    final size = tester.getSize(offer);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });
}
