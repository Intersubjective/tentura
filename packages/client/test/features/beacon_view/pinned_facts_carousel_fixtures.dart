import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart';

const carouselPhone = Size(375, 667);
const carouselDesktop = Size(1440, 900);
final factL10n = lookupL10n(const Locale('en'));
final carouselCards = inOverviewBody(find.byType(BeaconPinnedFactCard));
final factsOpen = inOverviewBody(
  find.byKey(TestIds.key(TestIds.beaconFactsOpen)),
);
final factsSheetTitle = find.text(factL10n.beaconFactsSheetTitle);
final factsSheet = find.ancestor(
  of: factsSheetTitle,
  matching: find.byType(TenturaSheetBody),
);

Finder insideFactSurface(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder factCardWithText(Finder surface, String text) => insideFactSurface(
  surface,
  find.byWidgetPredicate(
    (widget) => widget is BeaconPinnedFactCard && widget.fact.factText == text,
    description: 'pinned fact card with text "$text"',
  ),
);

Finder get horizontalFacts => inOverviewBody(
  find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable &&
        axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
    description: 'horizontal facts viewport',
  ),
);

String factText(int index) => 'Gate instruction $index';

BeaconFactCard carouselFact(
  int index, {
  String? text,
  int visibility = BeaconFactCardVisibilityBits.public,
  int status = BeaconFactCardStatusBits.active,
  String pinnedBy = kBeaconViewHarnessAuthorId,
  List<RoomMessageAttachment> attachments = const [],
}) => BeaconFactCard(
  id: 'gate-fact-$index',
  beaconId: kBeaconViewHarnessBeaconId,
  factText: text ?? factText(index),
  visibility: visibility,
  pinnedBy: pinnedBy,
  pinnedByTitle: 'Gate coordinator',
  createdAt: kBeaconViewHarnessNow.subtract(Duration(days: index)),
  status: status,
  attachments: attachments,
);

Future<BeaconViewHarness> pumpFactOverview(
  WidgetTester tester,
  List<BeaconFactCard> facts, {
  Size size = const Size(375, 667),
  TargetPlatform platform = TargetPlatform.android,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  DateTime? seenAt,
  void Function()? registerFakes,
  BeaconThreadsRepository? roomRepo,
  String description = '',
  bool asCoordinator = true,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final viewer = asCoordinator
      ? beaconViewHarnessAuthorState()
      : overviewHelperState(photos: 0);
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: locale,
    textScaler: textScaler,
    viewTab: 'now',
    beaconState: viewer.copyWith(
      forwardsLoad: ForwardsLoad.loaded,
      beacon: viewer.beacon.copyWith(description: description),
      factCards: facts,
      pinnedFactsSeenAt: seenAt,
    ),
    threadsState: beaconViewHarnessThreadsState(authorId: viewer.myProfile.id),
    afterGetItRegistered: registerFakes,
    roomRepo: roomRepo,
    appBuilder: (context, child) => Theme(
      data: Theme.of(context).copyWith(platform: platform),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: child!,
      ),
    ),
  );
  addTearDown(harness.beaconViewCubit.close);
  addTearDown(harness.threadsCubit.close);
  await tester.pumpAndSettle();
  return harness;
}

Future<void> revealCarousel(WidgetTester tester) async {
  expect(horizontalFacts, findsOneWidget);
  await tester.ensureVisible(horizontalFacts);
  await tester.pumpAndSettle();
}

ScrollPosition scrollPosition(WidgetTester tester, Finder scrollable) =>
    tester.state<ScrollableState>(scrollable).position;

void expectCardInFactsSheet(WidgetTester tester, String text) {
  expect(factsSheetTitle, findsOneWidget);
  final card = factCardWithText(factsSheet, text);
  expect(card, findsOneWidget);
  final list = find.ancestor(of: card, matching: find.byType(Scrollable)).first;
  final viewport = tester.getRect(list);
  final bounds = tester.getRect(card);
  expect(bounds.top, greaterThanOrEqualTo(viewport.top - 1));
  expect(bounds.bottom, lessThanOrEqualTo(viewport.bottom + 1));
  expect(card.hitTestable(), findsOneWidget);
}
