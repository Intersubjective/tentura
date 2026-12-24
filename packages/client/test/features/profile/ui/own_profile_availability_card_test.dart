import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/features/profile/ui/sheet/availability_sheet.dart';
import 'package:tentura/features/profile/ui/widget/profile_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../../support/profile_screen_harness.dart';
import 'own_profile_screen_fixture.dart';

final _today = DateTime.utc(2026, 8, 14);
final _resumeOn = DateTime.utc(2026, 8, 20);
final _change = find.byKey(const Key('availability_change_action'));

void main() {
  setUpAll(initializeDateFormatting);

  for (final (label, availability, tone, dark) in [
    ('open', Availability.open(), TenturaTone.neutral, false),
    ('limited', const Availability(isLimited: true), TenturaTone.info, false),
    (
      'paused in light mode',
      Availability(resumeOn: _resumeOn, isLimited: true),
      TenturaTone.warn,
      false,
    ),
    (
      'paused in dark mode',
      Availability(resumeOn: _resumeOn, isLimited: true),
      TenturaTone.warn,
      true,
    ),
  ]) {
    testWidgets(
      '$label availability shares one card row with its icon and Change',
      (
        tester,
      ) async {
        await _pumpAvailability(tester, availability, dark: dark);
        final l10n = lookupL10n(const Locale('en'));
        final status = find.text(
          ownAvailabilityPrimaryLine(l10n, availability, _today),
        );
        final statusWidget = find.ancestor(
          of: status,
          matching: find.byType(TenturaStatusText),
        );
        expect(statusWidget, findsOneWidget);
        expect(tester.widget<TenturaStatusText>(statusWidget).tone, tone);
        if (tone == TenturaTone.warn) {
          final paragraph = tester.renderObject<RenderParagraph>(status);
          final context = tester.element(status);
          expect(paragraph.text.style?.color, context.tt.warn);
          expect(
            paragraph.text.style?.color,
            isNot(Theme.of(context).colorScheme.tertiary),
          );
        }

        expect(_change, findsOneWidget);
        expect(tester.widget(_change), isA<TenturaTextAction>());
        final row = _ancestor<Row>(tester, _change);
        expect(row, isNotNull);
        expect(_ancestor<Row>(tester, statusWidget), same(row));
        final card = _ancestor<TenturaTechCard>(tester, find.byWidget(row!));
        expect(card, isNotNull);

        final icon = inside(
          find.byWidget(card!),
          find.byIcon(Icons.event_available_outlined),
        );
        expect(icon, findsOneWidget);
        expect(_ancestor<Row>(tester, icon), same(row));
        if (availability.resumeOn != null && availability.isLimited) {
          final secondary = find.text(l10n.availabilitySelfThenLimited);
          expect(secondary, findsOneWidget);
          expect(_ancestor<TenturaStatusText>(tester, secondary), isNotNull);
          expect(_ancestor<TenturaTechCard>(tester, secondary), same(card));
        }
      },
    );
  }

  testWidgets('Change in the availability card opens the availability sheet', (
    tester,
  ) async {
    await _pumpAvailability(tester, Availability.open());
    final change = inside(find.byType(TenturaTechCard), _change);
    expect(change, findsOneWidget);
    await tester.tap(change);
    await tester.pumpAndSettle();
    final sheet = find.byType(AvailabilitySheetBody);
    expect(sheet, findsOneWidget);
    expect(
      inside(sheet, find.byKey(const Key('availability_limited_switch'))),
      findsOneWidget,
    );
  });
}

T? _ancestor<T extends Widget>(WidgetTester tester, Finder finder) =>
    tester.element(finder).findAncestorWidgetOfExactType<T>();

Future<void> _pumpAvailability(
  WidgetTester tester,
  Availability availability, {
  bool dark = false,
}) async {
  final viewer = _AvailabilityProfile(
    ownProfile.copyWith(availability: availability),
  );
  addTearDown(viewer.close);
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      dark: dark,
      home: Scaffold(
        body: CustomScrollView(
          slivers: [
            ProfileBody(
              profile: viewer.state.profile,
              profileCubit: viewer,
              clock: () => _today,
              part: ProfileBodyPart.identity,
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _AvailabilityProfile extends LoadedOwnProfile {
  _AvailabilityProfile(super.profile);

  @override
  bool get isAvailabilityLimitedInFlight => false;

  @override
  bool get isAvailabilityPauseInFlight => false;
}
