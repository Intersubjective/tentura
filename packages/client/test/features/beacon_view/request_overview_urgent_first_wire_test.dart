// Real path: a Request with a pending help offer and photos, read through the
// GraphQL wire, Ferry, the mapper, the repository and BeaconViewCubit, opens
// on the phone Overview with the offer decision above the photo gallery.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'beacon_view_screen_harness.dart';
import 'request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, withRequestOfferWire;
import 'request_overview_fixtures.dart';

const _offerer = 'Uofferer00001';
const _photoIds = ['Ishelves00001', 'Ishelves00002'];

/// The offer fixture of the attention-panel wire test, with two large
/// photos on the Request row the server returns.
class _RequestWithPhotosWire extends RequestOfferWire {
  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    final response = await super.respond(request);
    if (request.operationName != 'BeaconFetchById') return response;
    final row = Map<String, dynamic>.of(
      response['beacon_by_pk'] as Map<String, dynamic>,
    );
    row['beacon_images'] = [
      for (final id in _photoIds)
        {
          '__typename': 'beacon_image',
          'image': {
            '__typename': 'image',
            'id': id,
            'author_id': author.id,
            'hash': '',
            'width': 4000,
            'height': 3000,
            'created_at': '2026-08-14T12:00:00Z',
          },
        },
    ];
    return {...response, 'beacon_by_pk': row};
  }
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final locale in const [Locale('ru'), Locale('en')]) {
    testWidgets(
      'a Request read from the server with a pending offer and photos shows '
      'the decision above the gallery at 375×667 (${locale.languageCode})',
      (tester) async {
        await usePhoneSurface(tester);
        final wire = _RequestWithPhotosWire();
        await withRequestOfferWire(
          tester,
          wire,
          locale: locale,
          size: kPhoneSurface,
          (cubit, _) async {
            expect(
              cubit.state.beacon.displayImages.map((image) => image.id),
              _photoIds,
              reason: 'The photos come from the server response',
            );
            expect(tester.takeException(), isNull, reason: 'No overflow');
            final tab = find.byKey(TestIds.key(TestIds.beaconTabNow));
            if (overviewReviewPanel.evaluate().isEmpty &&
                tab.evaluate().isNotEmpty) {
              await tester.tap(tab);
              await settleOverview(tester);
            }

            final accept = inOverviewBody(
              find.byKey(TestIds.key(TestIds.helpOfferAccept(_offerer))),
            );
            expect(overviewReviewPanel, findsOneWidget);
            expect(accept, findsOneWidget);
            expect(
              inside(
                accept,
                find.text(lookupL10n(locale).helpOfferAdmissionAccept),
              ),
              findsOneWidget,
            );
            final viewportTop = tester
                .getRect(find.byType(BeaconSurfaceTabs))
                .bottom;
            final acceptRect = tester.getRect(accept);
            expect(
              acceptRect.top,
              greaterThanOrEqualTo(viewportTop - 0.5),
              reason: 'Accept is not under the toolbar and tabs',
            );
            expect(
              acceptRect.bottom,
              lessThanOrEqualTo(kPhoneSurface.height + 0.5),
              reason: 'Accept is visible at 375×667 without scrolling',
            );

            // The review panel may be offstage by the time the photos are
            // visible. Compare positions in the scroll content instead.
            final position = tester
                .state<ScrollableState>(overviewScrollable)
                .position;
            expect(position.pixels, 0);
            final reviewBottom = tester.getRect(overviewReviewPanel).bottom;
            await tester.scrollUntilVisible(
              overviewSituation,
              160,
              scrollable: overviewScrollable,
            );
            await settleOverview(tester);
            final situationBottom =
                tester.getRect(overviewSituation).bottom + position.pixels;
            await tester.scrollUntilVisible(
              overviewGallery,
              160,
              scrollable: overviewScrollable,
            );
            await settleOverview(tester);
            expect(overviewGallery, findsOneWidget);
            final galleryTop =
                tester.getRect(overviewGallery).top + position.pixels;
            expect(
              reviewBottom,
              lessThanOrEqualTo(galleryTop),
              reason: 'The offer decision comes before the photo gallery',
            );
            expect(
              situationBottom,
              lessThanOrEqualTo(galleryTop),
              reason: 'The current situation comes before the photo gallery',
            );
          },
        );
      },
    );
  }
}

Finder inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);
