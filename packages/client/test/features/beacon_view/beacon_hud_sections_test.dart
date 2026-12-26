import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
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
      final l10n = lookupL10n(const Locale('en'));
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.open)),
      );
      expect(find.text(l10n.beaconOutcomeSection), findsNothing);
    });

    testWidgets('a closed Request is completed and its chat readable', (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      await _pump(
        tester,
        BeaconHudOutcomeSection(beacon: _beacon(BeaconStatus.closed)),
      );
      expect(find.text(l10n.beaconOutcomeSection), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(
        find.text('No new offers or messages. The discussion stays readable.'),
        findsOneWidget,
      );
    });

    testWidgets('completion time is shown only when the Request has one', (
      tester,
    ) async {
      final closed = _beacon(BeaconStatus.closed);
      final time = _in(
        find.byType(BeaconHudOutcomeSection),
        find.textContaining(RegExp(r'\b\d{1,2}:\d{2}\b'), findRichText: true),
      );
      await _pump(tester, BeaconHudOutcomeSection(beacon: closed));
      expect(find.text('Completed'), findsOneWidget);
      expect(time, findsNothing);
      expect(tester.takeException(), isNull);

      await _pump(
        tester,
        BeaconHudOutcomeSection(
          beacon: closed.copyWith(
            statusChangedAt: DateTime(2026, 6, 30, 1, 11),
          ),
        ),
      );
      expect(time, findsOneWidget);
      expect(
        _in(
          find.byType(BeaconHudOutcomeSection),
          find.textContaining(
            '01:11',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the completed outcome names only its recorded contributors', (
      tester,
    ) async {
      final closed = _beacon(BeaconStatus.closed);
      final section = find.byType(BeaconHudOutcomeSection);
      final stack = _in(section, find.byType(TenturaAvatarStack));
      // Allow the names to be individual labels or part of a shared text line.
      Finder name(String name) => _in(
        section,
        find.textContaining(RegExp('\\b$name\\b'), findRichText: true),
      );
      await _pump(tester, BeaconHudOutcomeSection(beacon: closed));
      expect(stack, findsNothing);
      expect(name('Alex'), findsNothing);
      expect(name('Sam'), findsNothing);
      expect(
        _in(
          section,
          find.textContaining(
            RegExp('helper|contributor', caseSensitive: false),
            findRichText: true,
          ),
        ),
        findsNothing,
      );

      const contributors = [
        Profile(id: 'alex', displayName: 'Alex'),
        Profile(id: 'sam', displayName: 'Sam'),
      ];
      await _pump(
        tester,
        BeaconHudOutcomeSection(
          beacon: closed.copyWith(
            admittedHelperUsers: contributors,
            admittedHelperCount: 2,
          ),
        ),
      );
      expect(stack, findsOneWidget);
      expect(tester.widget<TenturaAvatarStack>(stack).profiles, contributors);
      expect(name('Alex'), findsOneWidget);
      expect(name('Sam'), findsOneWidget);
    });

    testWidgets(
      'a fourth admitted helper shows in the face pile and name overflow',
      (tester) async {
        const helpers = [
          Profile(id: 'h1', displayName: 'Alex'),
          Profile(id: 'h2', displayName: 'Sam'),
          Profile(id: 'h3', displayName: 'Jo'),
        ];
        final closed = _beacon(BeaconStatus.closed).copyWith(
          admittedHelperUsers: helpers,
          admittedHelperCount: 4,
        );
        final section = find.byType(BeaconHudOutcomeSection);
        final stack = _in(section, find.byType(TenturaAvatarStack));
        await _pump(tester, BeaconHudOutcomeSection(beacon: closed));
        expect(stack, findsOneWidget);
        final pile = tester.widget<TenturaAvatarStack>(stack);
        expect(pile.profiles, helpers);
        expect(pile.overflowCount, 1);
        expect(
          _in(section, find.textContaining('Alex, Sam, Jo, +1')),
          findsOneWidget,
        );
        expect(_in(section, find.textContaining('+2')), findsNothing);
      },
    );

    testWidgets(
      'helper overflow fits on a Russian phone surface',
      (tester) async {
        await usePhoneSurface(tester);
        const helpers = [
          Profile(id: 'h1', displayName: 'Алекс'),
          Profile(id: 'h2', displayName: 'Семён'),
          Profile(id: 'h3', displayName: 'Юля'),
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: BeaconHudOutcomeSection(
                beacon: _beacon(BeaconStatus.closed).copyWith(
                  admittedHelperUsers: helpers,
                  admittedHelperCount: 4,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Алекс, Семён, Юля, +1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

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
