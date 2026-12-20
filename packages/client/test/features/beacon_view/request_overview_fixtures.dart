// Shared fixtures for the member Overview reading-order tests: a Request with
// a pending decision, photos, a description and the child Requests section.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_child_requests_section.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_pinned_block.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import 'beacon_view_screen_harness.dart';

const kOverviewHelper = Profile(
  id: 'overview-helper',
  displayName: 'Mila Chen',
);
const kOverviewOfferMessage = 'I can bring a ladder and two boxes.';
const kOverviewChildTitle = 'Pack the books';
const kOverviewDescription =
    'The shelves are in the basement. Bring gloves; the stairs are narrow.';

/// Tall enough that every Overview sliver is laid out at once.
const kOverviewTallSurface = Size(390, 3200);

/// A large photo (camera resolution), as in the reported screenshot.
ImageEntity overviewPhoto(int index) => ImageEntity(
  id: 'Ioverviewphoto$index',
  authorId: kBeaconViewHarnessAuthorId,
  width: 4000,
  height: 3000,
);

List<ImageEntity> overviewPhotos(int count) => [
  for (var i = 0; i < count; i++) overviewPhoto(i),
];

TimelineHelpOffer overviewPendingOffer() => TimelineHelpOffer(
  user: kOverviewHelper,
  message: kOverviewOfferMessage,
  createdAt: kBeaconViewHarnessNow,
  updatedAt: kBeaconViewHarnessNow,
);

/// The author's view of an open Request.
BeaconViewState overviewAuthorState({
  int photos = 2,
  bool pendingOffer = true,
  String? title,
  String description = kOverviewDescription,
}) {
  final base = beaconViewHarnessAuthorState();
  final offers = pendingOffer
      ? [overviewPendingOffer()]
      : <TimelineHelpOffer>[];
  return base.copyWith(
    beacon: base.beacon.copyWith(
      title: title ?? base.beacon.title,
      description: description,
      images: overviewPhotos(photos),
    ),
    helpOffers: offers,
    offersRead: offers.isEmpty
        ? BeaconContextSlice.loadedEmpty
        : BeaconContextSlice.loaded,
    membershipRead: BeaconContextSlice.loaded,
    forwardsLoad: ForwardsLoad.loaded,
  );
}

/// A member who is not the author and has not offered help yet.
BeaconViewState overviewHelperState({int photos = 3}) {
  final author = overviewAuthorState(photos: photos, pendingOffer: false);
  return author.copyWith(
    beacon: author.beacon.copyWith(accessLevel: BeaconAccessLevel.member),
    myProfile: kOverviewHelper,
  );
}

Future<BeaconViewHarness> pumpOverview(
  WidgetTester tester,
  BeaconViewState state, {
  Size size = kOverviewTallSurface,
  Locale locale = const Locale('en'),
  UiEffectPort? uiEffects,
}) async {
  final hierarchy = createBeaconViewHarnessHierarchyCubit(
    state.beacon.id,
    activeChildren: [
      BeaconHierarchySummary(
        beaconId: 'pack-books',
        title: kOverviewChildTitle,
        status: BeaconStatus.open,
        publishedAt: kBeaconViewHarnessNow,
        isTombstone: false,
      ),
    ],
    capabilities: const BeaconHierarchyCapabilities(
      canListChildren: true,
      canCreateChild: true,
    ),
  );
  addTearDown(hierarchy.close);
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: locale,
    viewTab: 'now',
    beaconState: state,
    hierarchyCubit: hierarchy,
    uiEffects: uiEffects,
    threadsState: beaconViewHarnessThreadsState(authorId: state.myProfile.id),
    host: beaconViewHarnessHost(beaconId: state.beacon.id),
  );
  addTearDown(harness.threadsCubit.close);
  addTearDown(harness.beaconViewCubit.close);
  await settleOverview(tester);
  return harness;
}

Future<void> settleOverview(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder inOverviewBody(Finder matching, {bool skipOffstage = true}) =>
    find.descendant(
      of: find.byType(BeaconNowSurface),
      matching: matching,
      skipOffstage: skipOffstage,
    );

Finder overviewTitle(String title) => inOverviewBody(find.text(title));

Finder get overviewHeader => inOverviewBody(find.byType(BeaconDetailHeader));

Finder get overviewStatusPill => find.descendant(
  of: overviewHeader,
  matching: find.byType(TenturaStatusPill),
);

Finder get overviewReviewPanel => inOverviewBody(find.byType(HelpOfferTile));

Finder get overviewSituation =>
    inOverviewBody(find.byType(BeaconHudPinnedBlock));

Finder get overviewGallery => inOverviewBody(find.byType(BeaconImageGallery));

// The centre of a multi-photo collage is a gap, not an image tap target.
Finder get overviewPhotosOnScreen => find
    .descendant(
      of: overviewGallery,
      matching: find.byType(InkWell),
    )
    .hitTestable();

Finder get overviewDescription =>
    inOverviewBody(find.byType(BeaconHudEssenceSection));

Finder get overviewChildRequests =>
    inOverviewBody(find.byType(BeaconChildRequestsSection));

Finder get overviewChildTitle => find.descendant(
  of: overviewChildRequests,
  matching: find.text(kOverviewChildTitle, findRichText: true),
);

Finder get overviewScrollable => inOverviewBody(find.byType(Scrollable)).first;

/// The labelled filled/outlined button that names [label] in Overview.
Finder overviewActionButton(String label, {bool skipOffstage = true}) =>
    find.ancestor(
      of: inOverviewBody(
        find.text(label, findRichText: true, skipOffstage: skipOffstage),
        skipOffstage: skipOffstage,
      ),
      matching: find.byWidgetPredicate(
        (widget) => widget is ButtonStyleButton,
        skipOffstage: skipOffstage,
      ),
    );

/// Asserts that [sections] are laid out top to bottom in the given order.
void expectTopToBottom(
  WidgetTester tester,
  List<(String, Finder)> sections,
) {
  for (final (name, finder) in sections) {
    expect(finder, findsOneWidget, reason: '$name is shown once in Overview');
  }
  for (var i = 1; i < sections.length; i++) {
    final (aboveName, above) = sections[i - 1];
    final (belowName, below) = sections[i];
    expect(
      tester.getRect(above).top,
      lessThan(tester.getRect(below).top),
      reason: '$aboveName must come before $belowName in Overview',
    );
  }
}
