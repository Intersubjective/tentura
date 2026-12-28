// Single-pane member Overview reads in decision order: the full title and
// lifecycle first, then the viewer's pending decision and the current
// situation, and only then the photos, the description and child Requests.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../../support/phone_surface.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart';
import 'request_overview_order_scroll_scenario.dart';

const _ru = Locale('ru');
const _en = Locale('en');
final _l10nEn = lookupL10n(_en);
final _l10nRu = lookupL10n(_ru);

/// A 300-character title: far more than three lines at phone width.
final _longTitle = () {
  const sentence =
      'Помогите перенести книжные стеллажи из подвала старой библиотеки ';
  final buffer = StringBuffer();
  while (buffer.length < 300) {
    buffer.write(sentence);
  }
  return buffer.toString().substring(0, 300);
}();

Finder _accept(L10n l10n) =>
    overviewActionButton(l10n.helpOfferAdmissionAccept);

Finder _offerHelp(L10n l10n) => overviewActionButton(l10n.labelOfferHelp);

Future<void> _phone(WidgetTester tester) async {
  await usePhoneSurface(tester);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
}

/// The visible Overview area under the pinned toolbar and tabs.
Rect _overviewViewport(WidgetTester tester) {
  final tabs = tester.getRect(find.byType(BeaconSurfaceTabs));
  return Rect.fromLTRB(
    0,
    tabs.bottom,
    kPhoneSurface.width,
    kPhoneSurface.height,
  );
}

void _expectFullyVisible(
  WidgetTester tester,
  Finder target,
  String name,
) {
  expect(target, findsOneWidget, reason: '$name is on screen');
  final viewport = _overviewViewport(tester);
  final rect = tester.getRect(target);
  expect(
    rect.top,
    greaterThanOrEqualTo(viewport.top - 0.5),
    reason: '$name is not hidden under the toolbar and tabs',
  );
  expect(
    rect.bottom,
    lessThanOrEqualTo(viewport.bottom + 0.5),
    reason: '$name is fully inside the 375×667 viewport without scrolling',
  );
  expect(rect.left, greaterThanOrEqualTo(-0.5));
  expect(rect.right, lessThanOrEqualTo(viewport.right + 0.5));
}

/// Scrolls Overview down by touch until the photo gallery is laid out, and
/// asserts that [above] ends before the gallery starts. Both are measured in
/// scroll-content coordinates, so the check holds even when [above] has left
/// the lazily built range by the time the gallery is built.
Future<void> _expectGalleryBelow(
  WidgetTester tester,
  Finder above,
  String name,
) async {
  ScrollPosition position() =>
      tester.state<ScrollableState>(overviewScrollable).position;
  expect(above, findsOneWidget, reason: '$name is on screen');
  final aboveBottom = tester.getRect(above).bottom + position().pixels;
  for (var i = 0; i < 30 && overviewGallery.evaluate().isEmpty; i++) {
    await tester.drag(overviewScrollable, const Offset(0, -150));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settleOverview(tester);
  expect(
    overviewGallery,
    findsOneWidget,
    reason: 'The photo gallery is in Overview, below $name',
  );
  final galleryTop = tester.getRect(overviewGallery).top + position().pixels;
  expect(
    aboveBottom,
    lessThanOrEqualTo(galleryTop),
    reason: '$name ends before the photo gallery starts',
  );
}

String _pillText(WidgetTester tester) =>
    tester.widget<TenturaStatusPill>(overviewStatusPill).text;

void _expectHeaderFirst(WidgetTester tester, String title) {
  expect(overviewHeader, findsOneWidget);
  final scroll = tester.widget<CustomScrollView>(
    inOverviewBody(find.byType(CustomScrollView)),
  );
  expect(
    inside(find.byWidget(scroll.slivers.first), overviewHeader),
    findsOneWidget,
  );
  expectTopToBottom(tester, [
    ('the lifecycle pill', overviewStatusPill),
    ('the full title', inside(overviewHeader, find.text(title))),
  ]);
}

void _expectAuthorOrder(WidgetTester tester, String title) {
  _expectHeaderFirst(tester, title);
  expect(overviewReviewPanel, findsOneWidget);
  expect(
    tester.getRect(overviewReviewPanel).bottom,
    lessThanOrEqualTo(tester.getRect(overviewSituation).top),
    reason: 'The offer decision has precedence over the status card',
  );
  expectTopToBottom(tester, [
    ('the full title', overviewTitle(title)),
    ('the offer review panel', overviewReviewPanel),
    ('the current situation', overviewSituation),
    ('the photo gallery', overviewGallery),
    ('the description', overviewDescription),
    ('the child Requests', overviewChildRequests),
    ('the active child title', overviewChildTitle),
  ]);
  expect(
    tester.getRect(overviewHeader).bottom,
    lessThanOrEqualTo(tester.getRect(overviewReviewPanel).top),
  );
}

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(overviewScrollable).position;

// Collect positions while the corresponding slivers are visible, not after
// scrolling them out of the viewport. Check action counts again at the end.
Future<void> _checkActionsThroughScroll(
  WidgetTester tester, {
  required List<String> shown,
  List<String> absent = const [],
}) async {
  expect(_position(tester).pixels, 0);
  final bottoms = <String, double>{};
  double? galleryTop;
  for (var i = 0; i < 30; i++) {
    final offset = _position(tester).pixels;
    for (final label in absent) {
      expect(overviewActionButton(label), findsNothing, reason: label);
    }
    for (final label in shown) {
      final button = overviewActionButton(label);
      if (button.hitTestable().evaluate().isNotEmpty) {
        expect(button, findsOneWidget, reason: label);
        expect(tester.widget<ButtonStyleButton>(button).enabled, isTrue);
        bottoms[label] = tester.getRect(button).bottom + offset;
      }
    }
    if (overviewPhotosOnScreen.evaluate().isNotEmpty) {
      galleryTop = tester.getRect(overviewGallery).top + offset;
    }
    if (offset >= _position(tester).maxScrollExtent) break;
    await tester.drag(overviewScrollable, const Offset(0, -220));
    await settleOverview(tester);
  }
  expect(tester.takeException(), isNull);
  expect(_position(tester).pixels, greaterThan(0));
  expect(_position(tester).extentAfter, 0);
  expect(overviewChildTitle.hitTestable(), findsOneWidget);
  expect(galleryTop, isNotNull);
  // At the bottom the first slivers are mounted but outside the viewport.
  for (final label in shown) {
    expect(
      overviewActionButton(label, skipOffstage: false),
      findsOneWidget,
      reason: label,
    );
    expect(bottoms[label], isNotNull, reason: '$label was reachable');
  }
  for (final label in shown) {
    expect(
      bottoms[label],
      lessThanOrEqualTo(galleryTop!),
      reason: '$label comes before the photo gallery',
    );
  }
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  group('Member Overview order', () {
    testWidgets(
      'author with a pending offer reads title and status, the offer, the '
      'current situation, then photos, description and child Requests',
      (tester) async {
        final state = overviewAuthorState();
        await pumpOverview(tester, state);
        expect(tester.takeException(), isNull);
        expect(_position(tester).pixels, 0);
        _expectAuthorOrder(tester, state.beacon.title);
      },
    );

    testWidgets(
      'until the offers and the reach are read, nothing stands under the '
      'progress that they would push down',
      (tester) async {
        final author = overviewAuthorState();
        final harness = await pumpOverview(
          tester,
          author.copyWith(
            load: BeaconViewLoad.contentRead,
            offersRead: BeaconContextSlice.unresolved,
            membershipRead: BeaconContextSlice.unresolved,
          ),
        );
        expect(inOverviewBody(find.byType(LinearPiActive)), findsOneWidget);
        expect(overviewReviewPanel, findsNothing);
        expect(overviewSituation, findsNothing);
        expect(overviewDescription, findsNothing);

        harnessSetBeaconViewState(
          harness.beaconViewCubit,
          author.copyWith(load: BeaconViewLoad.ready),
        );
        await tester.pump();
        await tester.pump();
        // All at once: no block grows above another one.
        final situation = tester.getRect(overviewSituation).top;
        expect(tester.getRect(overviewReviewPanel).height, greaterThan(100));
        await settleOverview(tester);
        expect(tester.getRect(overviewSituation).top, situation);
        _expectAuthorOrder(tester, author.beacon.title);
      },
    );

    testWidgets(
      'a helper reads the gist right after the next step',
      (tester) async {
        final base = overviewHelperState(photos: 0);
        await pumpOverview(tester, base.copyWith(isHelpOffered: true));
        expectTopToBottom(tester, [
          (
            'the next step',
            inOverviewBody(find.text(_l10nEn.requestStepNotSet)),
          ),
          ('the description', overviewDescription),
          (
            'the helpers',
            inOverviewBody(
              find.text(_l10nEn.beaconHudCounterHelpersShort(0)),
            ),
          ),
          ('the reach', inOverviewBody(find.byIcon(Icons.send_outlined))),
        ]);
      },
    );

    testWidgets(
      'a finished Request reads its result, the gist, then the reach',
      (tester) async {
        final base = overviewAuthorState(photos: 0, pendingOffer: false);
        await pumpOverview(
          tester,
          base.copyWith(
            beacon: base.beacon.copyWith(
              status: BeaconStatus.closed,
              statusChangedAt: kBeaconViewHarnessNow,
            ),
            viewerForwardEdges: [
              ForwardEdge(
                id: 'edge-1',
                beaconId: base.beacon.id,
                createdAt: kBeaconViewHarnessNow,
                sender: base.myProfile,
                recipient: kOverviewHelper,
              ),
            ],
          ),
        );
        expectTopToBottom(tester, [
          (
            'the result',
            inOverviewBody(find.byType(BeaconHudOutcomeSection)),
          ),
          ('the description', overviewDescription),
          (
            'the reach',
            inOverviewBody(find.text(_l10nEn.requestReachForwardedTo(1))),
          ),
        ]);
      },
    );

    testWidgets(
      'without any decision Overview shows no empty decision section and '
      'still leads with the title before situation, photos and text',
      (tester) async {
        await pumpOverview(tester, overviewAuthorState(pendingOffer: false));
        expect(tester.takeException(), isNull);

        _expectHeaderFirst(tester, beaconViewHarnessAuthorState().beacon.title);
        expect(overviewReviewPanel, findsNothing);
        expect(
          inOverviewBody(find.byType(LinearPiActive)),
          findsNothing,
          reason: 'No loading placeholder stands in for a missing decision',
        );
        expect(
          inOverviewBody(find.text(_l10nEn.requestOffersReadFailed)),
          findsNothing,
          reason: 'No retry card stands in for a missing decision',
        );
        expect(
          _offerHelp(_l10nEn),
          findsNothing,
          reason: 'The author is never offered an Offer help action',
        );
        final title = overviewTitle(
          beaconViewHarnessAuthorState().beacon.title,
        );
        expectTopToBottom(tester, [
          ('the Request header', overviewHeader),
          ('the current situation', overviewSituation),
        ]);
        // Nothing sits between the header and the current situation: no
        // empty card is kept for the decision that is not there.
        final headerBottom = tester.getRect(overviewHeader).bottom;
        final situationTop = tester.getRect(overviewSituation).top;
        final between =
            inOverviewBody(
              find.byWidgetPredicate(
                (w) => w is TenturaTechCard || w is Card || w is HelpOfferTile,
              ),
            ).evaluate().where((element) {
              final rect = tester.getRect(find.byWidget(element.widget).first);
              return rect.top >= headerBottom - 0.5 && rect.top < situationTop;
            });
        expect(
          between,
          isEmpty,
          reason: 'No empty decision card between the header and the situation',
        );
        expectTopToBottom(tester, [
          ('the Request header', overviewHeader),
          ('the full title', title),
          ('the current situation', overviewSituation),
          ('the photo gallery', overviewGallery),
          ('the description', overviewDescription),
          ('the child Requests', overviewChildRequests),
        ]);
      },
    );

    for (final count in [0, 1, 3]) {
      testWidgets(
        'with $count photo(s) Overview shows ${count == 0 ? 'no gallery' : 'one gallery of every photo after the current situation'}',
        (tester) async {
          await pumpOverview(
            tester,
            overviewAuthorState(photos: count, pendingOffer: false),
          );
          expect(tester.takeException(), isNull);
          if (count == 0) {
            expect(overviewGallery, findsNothing);
            expect(
              inOverviewBody(find.byType(TenturaPhotoCollage)),
              findsNothing,
            );
            expectTopToBottom(tester, [
              ('the current situation', overviewSituation),
              ('the description', overviewDescription),
              ('the child Requests', overviewChildTitle),
            ]);
            return;
          }
          expect(overviewGallery, findsOneWidget);
          final collage = tester.widget<TenturaPhotoCollage>(
            find.descendant(
              of: overviewGallery,
              matching: find.byType(TenturaPhotoCollage),
            ),
          );
          expect(collage.images, hasLength(count));
          expectTopToBottom(tester, [
            ('the current situation', overviewSituation),
            ('the photo gallery', overviewGallery),
          ]);
        },
      );
    }

    testWidgets(
      'a photo-identity Request shows no photo thumbnail beside the title, '
      'while the gallery still shows the photo',
      (tester) async {
        final base = overviewAuthorState(photos: 1, pendingOffer: false);
        final photo = base.beacon.images.single;
        final state = base.copyWith(
          beacon: base.beacon.copyWith(
            coverSource: BeaconCoverSource.photo,
            coverImageId: photo.id,
          ),
        );
        expect(state.beacon.identity, isA<BeaconIdentityPhoto>());
        await pumpOverview(tester, state);
        expect(tester.takeException(), isNull);

        final title = overviewTitle(state.beacon.title);
        expect(title, findsOneWidget);
        expect(
          overviewHeader,
          findsOneWidget,
          reason: 'The Request header is part of the Overview body',
        );
        expect(
          inside(overviewHeader, title),
          findsOneWidget,
          reason: 'The full title is in the Overview header',
        );
        expect(
          inside(overviewHeader, find.byType(BeaconIdentityTile)),
          findsNothing,
          reason: 'The Overview header carries no identity thumbnail',
        );
        final titleRect = tester.getRect(title);
        final onTitleLine = inOverviewBody(find.byType(BeaconIdentityTile))
            .evaluate()
            .where((element) {
              final rect = tester.getRect(find.byWidget(element.widget).first);
              return rect.bottom > titleRect.top && rect.top < titleRect.bottom;
            });
        expect(
          onTitleLine,
          isEmpty,
          reason: 'No photo thumbnail sits on the title line',
        );
        final collage = tester.widget<TenturaPhotoCollage>(
          find.descendant(
            of: overviewGallery,
            matching: find.byType(TenturaPhotoCollage),
          ),
        );
        expect(collage.images, hasLength(1));
      },
    );

    testWidgets(
      'author sees one Accept and Decline before the gallery through a full scroll',
      (tester) async {
        await _phone(tester);
        await pumpOverview(
          tester,
          overviewAuthorState(),
          size: kPhoneSurface,
          locale: _ru,
        );
        await _checkActionsThroughScroll(
          tester,
          shown: [
            _l10nRu.helpOfferAdmissionAccept,
            _l10nRu.helpOfferAdmissionDecline,
          ],
        );
        expect(
          inOverviewBody(
            find.byType(HelpOfferTile, skipOffstage: false),
            skipOffstage: false,
          ),
          findsOneWidget,
        );
      },
    );

    for (final watching in [false, true]) {
      testWidgets(
        'Offer help and ${watching ? 'Stop watching instead of Watch' : 'Watch'} '
        'appear once before the gallery through a full scroll',
        (tester) async {
          await _phone(tester);
          final state = overviewHelperState().copyWith(
            inboxStatus: watching
                ? InboxItemStatus.watching
                : InboxItemStatus.needsMe,
          );
          await pumpOverview(tester, state, size: kPhoneSurface, locale: _ru);
          await _checkActionsThroughScroll(
            tester,
            shown: [
              if (watching)
                _l10nRu.beaconHeaderStopWatching
              else
                _l10nRu.beaconHeaderWatch,
              _l10nRu.labelOfferHelp,
            ],
            absent: [
              if (watching)
                _l10nRu.beaconHeaderWatch
              else
                _l10nRu.beaconHeaderStopWatching,
              _l10nRu.closureHelperOpenReview,
            ],
          );
        },
      );
    }

    testWidgets(
      'a member with a final check sees one review action before the gallery through a full scroll',
      (tester) async {
        await _phone(tester);
        final base = overviewHelperState();
        final state = base.copyWith(
          beacon: base.beacon.copyWith(status: BeaconStatus.reviewOpen),
          roomParticipants: [
            ...base.roomParticipants,
            base.roomParticipants.single.copyWith(
              id: 'p-helper',
              userId: kOverviewHelper.id,
              role: BeaconParticipantRoleBits.helper,
            ),
          ],
          closureRead: BeaconContextSlice.loaded,
          closureState: ClosureState(
            epoch: 1,
            status: BeaconStatus.reviewOpen.smallintValue,
            role: ClosureRole.voter,
            members: const [],
            closesAt: DateTime.utc(2027, 5, 6),
          ),
        );
        await pumpOverview(tester, state, size: kPhoneSurface, locale: _ru);
        await _checkActionsThroughScroll(
          tester,
          shown: [
            _l10nRu.closureHelperOpenReview,
          ],
          absent: [_l10nRu.labelOfferHelp, _l10nRu.beaconHeaderWatch],
        );
      },
    );

    testWidgets(
      'with enough help only a backup offer precedes the gallery, not Watch or final check',
      (tester) async {
        await _phone(tester);
        final base = overviewHelperState();
        final state = base.copyWith(
          beacon: base.beacon.copyWith(status: BeaconStatus.enoughHelp),
          inboxStatus: InboxItemStatus.needsMe,
        );
        await pumpOverview(tester, state, size: kPhoneSurface, locale: _ru);
        await _checkActionsThroughScroll(
          tester,
          shown: [
            _l10nRu.beaconOfferHelpAsBackup,
          ],
          absent: [
            _l10nRu.labelOfferHelp,
            _l10nRu.beaconHeaderWatch,
            _l10nRu.closureHelperOpenReview,
          ],
        );
      },
    );

    testWidgets(
      'a live close keeps the order, updates the status pill and adds no '
      'duplicate action',
      (tester) async {
        final open = overviewAuthorState();
        final harness = await pumpOverview(tester, open);
        final openPill = _pillText(tester);

        harnessSetBeaconViewState(
          harness.beaconViewCubit,
          open.copyWith(
            beacon: open.beacon.copyWith(
              status: BeaconStatus.closed,
              statusChangedAt: kBeaconViewHarnessNow,
            ),
          ),
        );
        await settleOverview(tester);
        expect(tester.takeException(), isNull);

        expect(overviewStatusPill, findsOneWidget);
        expect(
          _pillText(tester),
          isNot(openPill),
          reason: 'The status pill follows the live status change',
        );
        // The offer the author was reviewing stays pinned in its panel after
        // the close (existing review panel behaviour): still one panel and
        // one Accept, never a second copy.
        expect(overviewReviewPanel, findsOneWidget);
        expect(_accept(_l10nEn), findsOneWidget);
        expect(
          overviewActionButton(_l10nEn.helpOfferAdmissionDecline),
          findsOneWidget,
        );
        expect(_offerHelp(_l10nEn), findsNothing);
        expect(_pillText(tester), _l10nEn.beaconPhaseClosed);
        _expectAuthorOrder(tester, open.beacon.title);
      },
    );
  });

  group('Overview at 375×667 in Russian', () {
    testWidgets(
      'with a pending offer and large photos the review action is fully '
      'visible at the top and ends before the gallery',
      (tester) async {
        await _phone(tester);
        await pumpOverview(
          tester,
          overviewAuthorState(),
          size: kPhoneSurface,
          locale: _ru,
        );
        expect(tester.takeException(), isNull, reason: 'No overflow');

        expect(_position(tester).pixels, 0);
        _expectHeaderFirst(tester, beaconViewHarnessAuthorState().beacon.title);
        final accept = _accept(_l10nRu);
        _expectFullyVisible(tester, accept, 'Accept');
        _expectFullyVisible(tester, overviewReviewPanel, 'The review panel');
        await _expectGalleryBelow(
          tester,
          overviewReviewPanel,
          'The review panel',
        );
      },
    );

    testWidgets(
      'a helper sees Offer help fully at the top, before the photos',
      (tester) async {
        await _phone(tester);
        await pumpOverview(
          tester,
          overviewHelperState(),
          size: kPhoneSurface,
          locale: _ru,
        );
        expect(tester.takeException(), isNull, reason: 'No overflow');

        expect(_position(tester).pixels, 0);
        final offer = _offerHelp(_l10nRu);
        _expectFullyVisible(tester, offer, 'Offer help');
        await _expectGalleryBelow(tester, offer, 'Offer help');
      },
    );

    for (final status in [BeaconStatus.closed, BeaconStatus.reviewOpen]) {
      testWidgets(
        'on a ${status.name} Request without a closure snapshot a helper sees '
        'no Offer help, Watch or final check anywhere in Overview',
        (tester) async {
          await _phone(tester);
          final open = overviewHelperState();
          await pumpOverview(
            tester,
            open.copyWith(
              beacon: open.beacon.copyWith(status: status),
              closureRead: BeaconContextSlice.loadedEmpty,
            ),
            size: kPhoneSurface,
            locale: _ru,
          );
          await _checkActionsThroughScroll(
            tester,
            shown: const [],
            absent: [
              _l10nRu.labelOfferHelp,
              _l10nRu.closureHelperOpenReview,
              _l10nRu.beaconHeaderWatch,
            ],
          );
          expectTopToBottom(tester, [
            ('the description', overviewDescription),
            ('the child Requests', overviewChildRequests),
          ]);
        },
      );
    }

    testWidgets(
      'a 300-character title is shown in full in the Overview header',
      (tester) async {
        await _phone(tester);
        expect(_longTitle.length, 300);
        await pumpOverview(
          tester,
          overviewAuthorState(title: _longTitle, pendingOffer: false),
          size: kPhoneSurface,
          locale: _ru,
        );
        expect(tester.takeException(), isNull, reason: 'No overflow');

        final title = inside(overviewHeader, find.text(_longTitle));
        expect(title, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(title);
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: 'The Overview title is not cut with an ellipsis',
        );
      },
    );
  });

  group('Visitor showcase', () {
    testWidgets(
      'keeps the author in the header before description and team; only '
      'member Overview puts the situation ahead of photos',
      (tester) async {
        final base = overviewHelperState(photos: 2);
        final state = base.copyWith(
          beacon: base.beacon.copyWith(
            accessLevel: BeaconAccessLevel.observer,
          ),
        );
        final harness = await pumpOverview(tester, state);
        expect(tester.takeException(), isNull);

        final showcase = find.byType(BeaconShowcaseSurface);
        expect(showcase, findsOneWidget);
        expect(find.byType(BeaconNowSurface), findsNothing);
        Finder inShowcase(Finder f) =>
            find.descendant(of: showcase, matching: f);
        final header = inShowcase(requestDetailHeader);
        expectTopToBottom(tester, [
          ('the visitor header', header),
          ('the description', inShowcase(find.byType(BeaconHudEssenceSection))),
          ('the team strip', inShowcase(find.byType(BeaconShowcaseTeamStrip))),
        ]);
        // The photos belong to the shared header here, not a separate
        // showcase section. They stay with the author in visitor mode.
        expectTopToBottom(tester, [
          ('the title', inside(header, find.text(state.beacon.title))),
          (
            'the author',
            inside(header, find.text(state.beacon.author.shownName)),
          ),
          (
            'the header photos',
            inside(header, find.byType(BeaconImageGallery)),
          ),
        ]);
        harnessSetBeaconViewState(harness.beaconViewCubit, base);
        await settleOverview(tester);
        expect(showcase, findsNothing);
        expectTopToBottom(tester, [
          ('the member header', overviewHeader),
          ('the current situation', overviewSituation),
          ('the photo gallery', overviewGallery),
        ]);
      },
    );
  });

  requestOverviewOrderScrollScenario();
}
