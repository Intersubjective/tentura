import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'beacon_view_screen_harness.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(body: child),
  ),
);

Beacon _beacon(BeaconStatus status) => Beacon.empty.copyWith(status: status);

const _longDescription =
    'Bring gloves.\nMeet at the gate.\nCollect tools.\n'
    'Clear the path.\nPlant the beds.\nWater each row.\nReturn the tools.';
const _sixLines =
    'Bring gloves.\nMeet at the gate.\nCollect tools.\n'
    'Clear the path.\nPlant the beds.\nWater each row.';

final _about = find.byType(BeaconHudEssenceSection);
Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Future<void> _pumpRequest(
  WidgetTester tester, {
  String description = _longDescription,
  Locale locale = const Locale('en'),
}) async {
  final author = beaconViewHarnessAuthorState();
  await pumpBeaconViewHarness(
    tester,
    size: kBeaconViewHarnessCompact,
    locale: locale,
    viewTab: 'now',
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        accessLevel: BeaconAccessLevel.author,
        description: description,
      ),
    ),
    threadsState: beaconViewHarnessThreadsState(),
  );
  await tester.pumpAndSettle();
}

Future<void> _revealAbout(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _about,
    160,
    scrollable: _in(
      find.byType(BeaconNowSurface),
      find.byType(Scrollable),
    ).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  group('BeaconHudOutcomeSection', () {
    testWidgets('a live Request has no outcome', (tester) async {
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.open)),
      );
      expect(find.text('OUTCOME'), findsNothing);
    });

    testWidgets('a closed Request is completed and its chat readable', (
      tester,
    ) async {
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.closed)),
      );
      expect(find.text('OUTCOME'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(
        find.text('No new offers or messages. The discussion stays readable.'),
        findsOneWidget,
      );
    });

    testWidgets('a cancelled Request says so', (tester) async {
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.cancelled)),
      );
      expect(find.text('Cancelled'), findsOneWidget);
    });

    testWidgets('a deleted Request carries no chat note', (tester) async {
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.deleted)),
      );
      expect(find.text('Deleted'), findsOneWidget);
      expect(
        find.text('No new offers or messages. The discussion stays readable.'),
        findsNothing,
      );
    });
  });

  group('Request About preview', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    for (final (language, moreLabel) in [('en', 'More'), ('ru', 'Подробнее')]) {
      testWidgets(
        'a long About description expands its six-line preview inline in $language',
        (tester) async {
          final locale = Locale(language);
          await _pumpRequest(tester, locale: locale);
          await _revealAbout(tester);
          final header = _in(_about, find.byType(TenturaSectionHeader));
          expect(
            tester.widget<TenturaSectionHeader>(header).label,
            lookupL10n(locale).beaconHudEssenceLabel,
          );
          final description = _in(_about, find.text(_longDescription));
          expect(tester.widget<Text>(description).maxLines, 6);
          expect(
            tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
            isTrue,
          );
          final route = ModalRoute.of(tester.element(description));
          expect(route, isNotNull);
          final more = _in(_about, find.text(moreLabel));
          expect(more, findsOneWidget);
          await tester.ensureVisible(more);
          await tester.tap(more);
          await tester.pumpAndSettle();
          expect(tester.widget<Text>(description).maxLines, isNull);
          expect(
            tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
            isFalse,
          );
          expect(ModalRoute.of(tester.element(description)), same(route));
          expect(route!.isCurrent, isTrue);
          expect(find.byType(TenturaSheetHeader), findsNothing);
        },
      );
    }

    testWidgets(
      'a six-line About description needs no expansion or Details action',
      (tester) async {
        await _pumpRequest(tester, description: _sixLines);
        await _revealAbout(tester);
        final description = _in(_about, find.text(_sixLines));
        expect(description, findsOneWidget);
        expect(_in(_about, find.text('More')), findsNothing);
        expect(
          _in(
            _about,
            find.text(lookupL10n(const Locale('en')).beaconDetailsSection),
          ),
          findsNothing,
        );
        expect(
          tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
          isFalse,
        );
      },
    );
  });
}
