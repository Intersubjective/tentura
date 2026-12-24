import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_filter_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'e2e_test_helpers.dart';

/// Start on the helper profile opened by the QA People row. Resize each
/// populated route in place, keeping the server data constant.
Future<List<String>> populatedScreenGeometry(
  WidgetTester tester,
  IntegrationFixture fixture,
) async {
  final issues = <String>[];
  addTearDown(tester.view.resetPhysicalSize);
  Future<void> widths(
    String surface,
    Finder content,
    void Function(double) measure,
  ) async {
    await pumpUntilVisible(tester, content);
    for (final width in [375.0, 390.0, 768.0, 1440.0]) {
      tester.view.physicalSize =
          Size(width, width < 600 ? 667 : 900) * tester.view.devicePixelRatio;
      await pumpBounded(tester, frames: 12);
      await pumpUntilVisible(tester, content);
      expect(
        MediaQuery.sizeOf(tester.element(content)).width,
        closeTo(width, .1),
        reason: surface,
      );
      measure(width);
    }
  }

  Finder parent(Finder child, Type type) =>
      find.ancestor(of: child, matching: find.byType(type)).first;
  void gutters(
    String surface,
    double width,
    Finder content,
    Finder owner, {
    double? cap,
  }) {
    final box = tester.getRect(content);
    final pane = tester.getRect(owner);
    final tt = tester.element(content).tt;
    final start = box.left - pane.left;
    final end = pane.right - box.right;
    final expected = cap == null
        ? tt.screenHPadding
        : ((pane.width - cap) / 2).clamp(tt.screenHPadding, double.infinity);
    if ((start - expected).abs() > .5 || (end - expected).abs() > .5) {
      issues.add('$surface $width: $start/$end expected $expected');
    }
  }

  final profile = find.byType(ProfileIdentityHeader).first;
  await widths(
    'Profile',
    profile,
    (w) => gutters('Profile', w, profile, parent(profile, CustomScrollView)),
  );
  final request = await createPublishedBeacon(
    title: uniqueRunId('screen-gutters'),
  );
  final post = await createPublishedPost(
    body: uniqueRunId('post-gutters'),
    recipientIds: [fixture.helperUserId],
  );
  await goToPath(tester, kPathMyWork);
  final card = find.byType(BeaconCardShell).first;
  await widths('Requests', card, (w) {
    final bar = find.byType(TenturaTopBar).first;
    expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
    expect(
      find.byType(HomeBottomNavigationBar),
      w < 600 ? findsOneWidget : findsNothing,
    );
    expect(
      find.byType(NavigationRail),
      w >= 600 ? findsOneWidget : findsNothing,
    );
    final nav = w < 600
        ? find.byType(HomeBottomNavigationBar)
        : find.byType(NavigationRail);
    final bounds = tester.getRect(nav);
    expect(bounds.shortestSide, greaterThanOrEqualTo(48));
    expect(bounds.left, closeTo(0, .5));
    if (w < 600) expect(bounds.width, closeTo(w, .5));
    // A wide desk may leave the second cell empty. The outer gutters
    // surround the whole list, not the first card in its two-column row.
    final scroll = parent(card, CustomScrollView);
    final context = tester.element(card);
    gutters(
      'Requests',
      w,
      scroll,
      parent(card, Scaffold),
      cap: context.windowClass == WindowClass.expanded
          ? TenturaSpacing.requestsContentMaxWidth
          : context.tt.contentMaxWidth,
    );
    final list = tester.getRect(scroll);
    final body = tester.getRect(card);
    final gap = context.tt.cardGap;
    if ((body.left - list.left).abs() > .5 ||
        ((body.width - list.width).abs() > .5 &&
            (2 * body.width + gap - list.width).abs() > .5)) {
      issues.add(
        'Requests $w: $body not aligned to $list with $gap dp grid gap',
      );
    }
  });
  // A single pane shows the full header only on Overview, and leaving the
  // split opens Discussion: open Overview at phone width, then widen.
  tester.view.physicalSize =
      const Size(375, 667) * tester.view.devicePixelRatio;
  await pumpBounded(tester, frames: 12);
  await goToPath(
    tester,
    '$kPathBeaconView/$request?$kQueryBeaconViewTab=$kBeaconViewTabNow',
  );
  final detail = find.byType(BeaconDetailHeader).first;
  await widths(
    'Request',
    detail,
    // The header's own scroll: the split's outer scroll, or Overview's
    // CustomScrollView in a single pane; both span the content column.
    (w) => gutters('Request', w, detail, parent(detail, Scrollable)),
  );
  await goToPath(tester, kPathInbox);
  final title = find.byType(TenturaPageTitle).first;
  await widths(
    'Activity',
    title,
    (w) => gutters(
      'Activity',
      w,
      title,
      parent(title, Scaffold),
      cap: tester.element(title).tt.contentMaxWidth,
    ),
  );
  await goToPath(tester, kPathConversations);
  final feed = find.byType(PostFeedCard).first;
  await widths(
    'Posts',
    feed,
    (w) => gutters(
      'Posts',
      w,
      feed,
      parent(feed, Scaffold),
      cap: tester.element(feed).tt.contentMaxWidth,
    ),
  );
  await goToPath(tester, '$kPathPostView/$post');
  final pin = find.byType(PostRootPinCard).first;
  // The page pin deliberately has a full-bleed tap target; measure the
  // author/preview row inside it, not the InkWell that owns the gutter.
  final preview = find.descendant(of: pin, matching: find.byType(Row)).first;
  await widths('Post', pin, (w) => gutters('Post', w, preview, pin));
  await openConstellation(tester);
  await setConstellationViewMode(tester, ConstellationViewMode.text);
  final person = find.byKey(
    Key('constellation.text.person.${fixture.helperUserId}'),
  );
  await widths(
    'Field list',
    person,
    (w) => gutters('Field list', w, person, parent(person, ListView)),
  );
  final cubit = readConstellationCubit(tester);
  unawaited(
    showConstellationFilterSheet(
      tester.element(find.byType(ConstellationTextView)),
      cubit: cubit,
    ),
  );
  final clear = find.byKey(const Key('constellation.filter.sheet_clear'));
  await widths('Field filters', clear, (w) {
    final wrap = parent(clear, Wrap);
    gutters('Field filters', w, wrap, parent(wrap, Column));
    final gap = tester.getRect(wrap).right - tester.getRect(clear).right;
    if (gap.abs() > .5) {
      issues.add('Field filters $w: clear action is $gap dp from end');
    }
  });
  Navigator.of(tester.element(clear)).pop();
  await pumpSettleBounded(tester);
  return issues;
}
