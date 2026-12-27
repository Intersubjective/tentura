// Scrolling the phone Overview by touch reaches the description and then the
// child Requests at the bottom, and returns to the full title at the top.
// Runs as a widget test and as the web integration test
// integration_test/request_overview_order_phone_web_test.dart.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/capability/ui/widget/capability_requirement_tags.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/schedule_date_format.dart';
import 'package:tentura/ui/widget/beacon_gallery_viewer.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart';

const _address = 'Old library, 12 Orchard Road';
final _l10nEn = lookupL10n(const Locale('en'));
const _title = 'Move the library shelves to the community centre';

Future<void> _dragBy(WidgetTester tester, double dy) async {
  await tester.drag(
    overviewScrollable,
    Offset(0, dy + dy.sign * kDragSlopDefault),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await settleOverview(tester);
}

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(overviewScrollable).position;

Future<void> _phoneViewport(WidgetTester tester) async {
  if (kIsWeb) {
    // On Flutter Web the browser window is the phone: the local runner
    // opens Chrome so that the app viewport is 375x667.
    final view = tester.view;
    final logical = view.physicalSize / view.devicePixelRatio;
    expect(
      logical.width,
      closeTo(kPhoneSurface.width, 1),
      reason: 'The web app viewport is 375 px wide',
    );
    expect(
      logical.height,
      closeTo(kPhoneSurface.height, 2),
      reason: 'The web app viewport is 667 px tall',
    );
  } else {
    await usePhoneSurface(tester);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
  }
}

void requestOverviewOrderScrollScenario() {
  group('Phone Overview', () {
    tearDown(unregisterBeaconViewHarnessGetIt);

    testWidgets(
      'touch scrolling reaches the description, then the child Requests, '
      'and returns to the full title at the top',
      (tester) async {
        await _phoneViewport(tester);
        await pumpOverview(
          tester,
          overviewAuthorState(title: _title),
          size: kPhoneSurface,
          locale: const Locale('ru'),
        );
        expect(tester.takeException(), isNull);
        final title = overviewTitle(_title);
        expect(title, findsOneWidget);
        final viewportTop = tester
            .getRect(find.byType(BeaconSurfaceTabs))
            .bottom;

        // Scroll down by touch until the end of Overview.
        final description = find.descendant(
          of: overviewDescription,
          matching: find.text(kOverviewDescription),
        );
        double? descriptionBottom;
        double? childrenTop;
        for (var i = 0; i < 40; i++) {
          await _dragBy(tester, -200);
          final offset = _position(tester).pixels;
          if (description.hitTestable().evaluate().isNotEmpty) {
            descriptionBottom = tester.getRect(description).bottom + offset;
          }
          if (overviewChildTitle.hitTestable().evaluate().isNotEmpty) {
            childrenTop = tester.getRect(overviewChildRequests).top + offset;
          }
          if (_position(tester).pixels >= _position(tester).maxScrollExtent) {
            break;
          }
        }
        expect(
          _position(tester).pixels,
          closeTo(_position(tester).maxScrollExtent, 1),
          reason: 'Touch scrolling reaches the end of Overview',
        );
        expect(
          descriptionBottom,
          isNotNull,
          reason: 'The description was visible',
        );
        expect(overviewChildTitle.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(overviewChildTitle).top,
          greaterThanOrEqualTo(viewportTop),
        );
        expect(
          tester.getRect(overviewChildTitle).bottom,
          lessThanOrEqualTo(kPhoneSurface.height),
        );
        expect(
          tester.getRect(overviewChildRequests).bottom,
          lessThanOrEqualTo(kPhoneSurface.height + 0.5),
          reason: 'The child Requests are fully reachable at the bottom',
        );
        expect(tester.takeException(), isNull);

        // And back to the top by touch.
        for (var i = 0; i < 40 && _position(tester).pixels > 0; i++) {
          await _dragBy(tester, 300);
        }
        expect(_position(tester).pixels, 0);
        expect(title, findsOneWidget);
        expect(
          tester.getRect(title).top,
          greaterThanOrEqualTo(viewportTop - 0.5),
          reason: 'The full title is visible again at the top',
        );
        expect(
          overviewStatusPill.hitTestable(),
          findsOneWidget,
          reason: 'The status is back above the title, not the title twice',
        );
        expect(
          tester.getRect(title).bottom,
          lessThanOrEqualTo(kPhoneSurface.height),
        );
        expect(
          tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isFalse,
        );
        expect(tester.takeException(), isNull);
        expect(
          descriptionBottom,
          lessThanOrEqualTo(childrenTop!),
          reason: 'The description comes before the child Requests',
        );
      },
    );
    testWidgets(
      'deadline, place, capability tags and the tappable author stay reachable in Overview',
      (tester) async {
        await _phoneViewport(tester);
        final base = overviewHelperState(photos: 2);
        final state = base.copyWith(
          beacon: base.beacon.copyWith(
            endAt: DateTime.utc(2027, 5, 6, 21),
            deadlineDate: DateTime.utc(2027, 5, 6),
            coordinates: const Coordinates(lat: 51.5, long: -0.1),
            addressLabel: _address,
            needs: const {'money'},
          ),
        );
        final effects = FakeUiEffectPort();
        await pumpOverview(
          tester,
          state,
          size: kPhoneSurface,
          uiEffects: effects,
        );
        expect(tester.takeException(), isNull);

        final schedule = formatScheduleSummary(
          state.beacon.startAt,
          state.beacon.endAt,
          deadlineDate: state.beacon.deadlineDate,
          l10n: _l10nEn,
          now: DateTime.now(),
        );
        expect(schedule, isNotEmpty);
        expect(
          inOverviewBody(find.text(schedule)),
          findsOneWidget,
          reason: 'The deadline summary stays in Overview',
        );
        expect(inOverviewBody(find.text(_address)), findsOneWidget);
        expect(
          inOverviewBody(find.byType(CapabilityRequirementTags)),
          findsOneWidget,
        );
        expect(inOverviewBody(find.text('Money')), findsOneWidget);

        // A helper sees whose Request this is, and the author opens the
        // author's profile.
        final author = state.beacon.author;
        final authorRow = inOverviewBody(
          find.textContaining(author.shownName, findRichText: true),
        );
        expect(
          authorRow,
          findsOneWidget,
          reason: 'The author row stays reachable in Overview',
        );
        await tester.ensureVisible(authorRow);
        await settleOverview(tester);
        effects.clear();
        await tester.tap(authorRow);
        await settleOverview(tester);
        expect(
          effects.emitted.whereType<NavigatePush>().map((e) => e.path),
          contains('$kPathProfileView/${author.id}'),
          reason: "Tapping the author opens the author's profile",
        );
      },
    );

    testWidgets(
      'the photo below Offer help opens the full-screen viewer',
      (tester) async {
        await _phoneViewport(tester);
        await pumpOverview(
          tester,
          overviewHelperState(photos: 2),
          size: kPhoneSurface,
        );
        final offer = overviewActionButton(_l10nEn.labelOfferHelp);
        expect(offer, findsOneWidget);
        final offerBottom = tester.getRect(offer).bottom;
        for (
          var i = 0;
          i < 20 && overviewPhotosOnScreen.evaluate().isEmpty;
          i++
        ) {
          await _dragBy(tester, -160);
        }
        expect(overviewPhotosOnScreen, findsWidgets);
        final galleryTop =
            tester.getRect(overviewGallery).top + _position(tester).pixels;
        await tester.tap(overviewPhotosOnScreen.first);
        await settleOverview(tester);
        expect(
          find.byType(BeaconGalleryViewer),
          findsOneWidget,
          reason: 'Tapping a photo opens the full-screen viewer',
        );
        expect(
          offerBottom,
          lessThanOrEqualTo(galleryTop),
          reason: 'The gallery opens from below Offer help',
        );
      },
    );
  });
}
