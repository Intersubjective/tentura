import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/filled_button_emphasis.dart';
import 'pinned_facts_carousel_fixtures.dart';
import 'beacon_view_screen_harness.dart';

Finder _inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _row(Finder label) =>
    find.ancestor(of: label, matching: find.byType(TenturaListRow));

Finder get _reachRow => find.ancestor(
  of: find.byIcon(Icons.send_outlined),
  matching: find.byType(TenturaListRow),
);

Future<void> _openOverview(
  WidgetTester tester, {
  required Size size,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  int facts = 0,
  bool pending = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final author = beaconViewHarnessAuthorState();
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    brightness: brightness,
    locale: locale,
    textScaler: textScaler,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        viewerCanForward: true,
        isDiscoverable: true,
      ),
      forwardsLoad: ForwardsLoad.loaded,
      offersRead: pending
          ? BeaconContextSlice.loaded
          : BeaconContextSlice.loadedEmpty,
      helpOffers: [
        if (pending)
          TimelineHelpOffer(
            user: const Profile(id: 'helper', displayName: 'Luka'),
            message: 'I can bring the ladder',
            roomAccess: 0,
            createdAt: kBeaconViewHarnessNow,
            updatedAt: kBeaconViewHarnessNow,
          ),
      ],
      factCards: [
        for (var index = 0; index < facts; index++)
          BeaconFactCard(
            id: 'fact-$index',
            beaconId: author.beacon.id,
            factText: 'Door code $index',
            visibility: BeaconFactCardVisibilityBits.public,
            pinnedBy: author.myProfile.id,
            createdAt: kBeaconViewHarnessNow,
            status: BeaconFactCardStatusBits.active,
          ),
      ],
    ),
    threadsState: beaconViewHarnessThreadsState(),
  );
  addTearDown(harness.beaconViewCubit.close);
  if (pending) {
    final offer = harness.beaconViewCubit.state.helpOffers.single;
    expect(offer.offerKind, TimelineHelpOffer.offerKindRegular);
    expect(offer.coordinationResponse, isNull);
  }
  expect(
    harness.beaconViewCubit.state.unansweredHelpOffersCount,
    pending ? 1 : 0,
  );
  await tester.pumpAndSettle();
  expect(find.byType(BeaconNowSurface), findsOneWidget);
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  group('Overview status card', () {
    for (final (size, width) in [
      (const Size(375, 667), 'phone'),
      (const Size(1440, 900), 'desktop'),
    ]) {
      for (final brightness in Brightness.values) {
        for (final facts in [0, 2]) {
          testWidgets(
            'one card orders Next step, Helpers, and Reach with $facts facts ($width, ${brightness.name})',
            (tester) async {
              await _openOverview(
                tester,
                size: size,
                brightness: brightness,
                facts: facts,
              );
              expect(tester.takeException(), isNull);
              final l10n = lookupL10n(const Locale('en'));
              final cards = find.ancestor(
                of: find.text(l10n.requestStepNotSet),
                matching: find.byType(TenturaTechCard),
              );
              expect(cards, findsOneWidget, reason: 'One status card');
              final rows = [
                _inside(cards, find.text(l10n.requestStepNotSet)),
                _inside(
                  cards,
                  find.text(l10n.beaconHudCounterHelpersShort(0)),
                ),
                _inside(cards, find.byIcon(Icons.send_outlined)),
              ];
              for (final row in rows) {
                expect(row, findsOneWidget);
                expect(_row(row), findsOneWidget);
              }
              final positions = rows
                  .map((row) => tester.getTopLeft(row).dy)
                  .toList();
              expect(positions[0], lessThan(positions[1]));
              expect(positions[1], lessThan(positions[2]));
              expect(
                find.textContaining('Pinned · ', findRichText: true),
                findsNothing,
              );
              if (facts == 0) {
                expect(carouselCards, findsNothing);
              } else {
                expect(horizontalFacts, findsOneWidget);
                expect(carouselCards, findsNWidgets(2));
                expect(
                  tester.getRect(horizontalFacts).top,
                  greaterThanOrEqualTo(tester.getRect(_reachRow).bottom),
                );
              }
            },
          );
        }
      }
    }

    for (final pending in [false, true]) {
      testWidgets(
        'the only Forward is in Reach and ${pending ? 'secondary while offers await a decision' : 'primary when no offer awaits a decision'}',
        (tester) async {
          await _openOverview(
            tester,
            size: const Size(390, 844),
            pending: pending,
          );
          final forward = find.text('Forward');
          expect(forward, findsOneWidget);
          final reach = _reachRow;
          final railForward = _inside(
            find.byType(BeaconOperationalHeaderCard),
            forward,
          );
          final button = find.ancestor(
            of: forward,
            matching: find.byType(FilledButton),
          );
          // FilledButton and FilledButton.tonal have the same runtime type.
          expect(button, findsOneWidget);
          final context = tester.element(button);
          final actual = tester.widget<FilledButton>(button);
          final reference = pending
              ? const FilledButton.tonal(onPressed: null, child: SizedBox())
              : const FilledButton(onPressed: null, child: SizedBox());
          expect(actual.onPressed, isNotNull);
          expect(
            (
              inReach: _inside(reach, button).evaluate().length,
              inRail: railForward.evaluate().length,
              emphasis: filledButtonEmphasis(actual, context),
            ),
            (
              inReach: 1,
              inRail: 0,
              emphasis: filledButtonEmphasis(reference, context),
            ),
          );
        },
      );
    }

    for (final (locale, step, helpers) in [
      (
        const Locale('en'),
        'Not set yet',
        'None yet — accept an offer to add one',
      ),
      (
        const Locale('ru'),
        'Не задан',
        'Пока нет — примите отклик',
      ),
    ]) {
      testWidgets(
        'empty rows use neutral wording and icon styling (${locale.languageCode})',
        (tester) async {
          await _openOverview(
            tester,
            size: locale.languageCode == 'ru'
                ? const Size(375, 667)
                : const Size(390, 844),
            locale: locale,
            textScaler: locale.languageCode == 'ru'
                ? const TextScaler.linear(1.3)
                : TextScaler.noScaling,
            facts: locale.languageCode == 'ru' ? 2 : 0,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overview fits at the configured phone size and scale',
          );
          final l10n = lookupL10n(locale);
          final stepRow = _row(find.text(step));
          final helpersRow = _row(
            find.text(l10n.beaconHudCounterHelpersShort(0)),
          );
          final leading = tester
              .widgetList<TenturaListRow>(helpersRow)
              .singleOrNull
              ?.leading;
          final icons = leading == null
              ? const <Icon>[]
              : tester.widgetList<Icon>(
                  find.descendant(
                    of: find.byWidget(leading),
                    matching: find.byType(Icon),
                    matchRoot: true,
                  ),
                );
          final neutralIcons = icons.where((icon) {
            final context = tester.element(find.byWidget(icon));
            return (icon.color ?? IconTheme.of(context).color) ==
                context.tt.icon;
          });
          expect(
            {
              'empty step in row': _inside(
                stepRow,
                find.text(step),
              ).evaluate().length,
              'empty helpers in row': _inside(
                helpersRow,
                find.text(helpers),
              ).evaluate().length,
              'neutral helpers icon': neutralIcons.length == 1,
              'old input-specific instruction': find
                  .textContaining(RegExp('Tap the pencil|Нажмите карандаш'))
                  .evaluate()
                  .length,
              if (locale.languageCode == 'ru')
                'localized pinned count': find
                    .text('Закреплено · 2', findRichText: true)
                    .evaluate()
                    .length,
              if (locale.languageCode == 'ru')
                'fact previews': carouselCards.evaluate().length,
            },
            {
              'empty step in row': 1,
              'empty helpers in row': 1,
              'neutral helpers icon': true,
              'old input-specific instruction': 0,
              if (locale.languageCode == 'ru') 'localized pinned count': 0,
              if (locale.languageCode == 'ru') 'fact previews': 2,
            },
          );
        },
      );
    }
  });
}
