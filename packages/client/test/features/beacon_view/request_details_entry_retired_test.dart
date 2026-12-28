import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_details_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_view_screen_harness.dart';

const _longDescription =
    'Bring gloves.\nMeet at the gate.\nCollect tools.\n'
    'Clear the path.\nPlant the beds.\nWater each row.\nReturn the tools.';
final _about = find.byType(BeaconHudEssenceSection);
final _details = find.byKey(TestIds.key(TestIds.beaconDetailsOpen));
Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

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

Future<void> _pumpRequest(
  WidgetTester tester, {
  Beacon? request,
  bool viewer = false,
}) async {
  final author = beaconViewHarnessAuthorState();
  await pumpBeaconViewHarness(
    tester,
    size: kBeaconViewHarnessCompact,
    viewTab: 'now',
    beaconState: author.copyWith(
      beacon: (request ?? author.beacon.copyWith(description: _longDescription))
          .copyWith(
            accessLevel: viewer
                ? BeaconAccessLevel.observer
                : BeaconAccessLevel.author,
          ),
      myProfile: viewer
          ? const Profile(id: 'recipient', displayName: 'Theo')
          : author.myProfile,
      roomParticipants: viewer ? const [] : author.roomParticipants,
    ),
    threadsState: beaconViewHarnessThreadsState(),
  );
  await tester.pumpAndSettle();
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'viewing a Request as a recipient or author never offers a Details sheet',
    (tester) async {
      final l10n = lookupL10n(const Locale('en'));
      await _pumpRequest(tester, viewer: true);
      expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
      expect(_details, findsNothing);
      expect(find.text(l10n.beaconDetailsSection), findsNothing);
      final readMore = find.text(l10n.beaconShowcaseReadMore);
      expect(readMore, findsOneWidget);
      final viewerRoute = ModalRoute.of(tester.element(readMore))!;
      await tester.ensureVisible(readMore);
      await tester.tap(readMore);
      await tester.pumpAndSettle();
      expect(viewerRoute.isCurrent, isTrue);
      expect(_details, findsNothing);
      expect(find.text(l10n.beaconDetailsSection), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());

      await _pumpRequest(tester);
      expect(find.byType(BeaconNowSurface), findsOneWidget);
      // Without an action for the viewer the card is there but empty.
      final header = find.byType(
        BeaconOperationalHeaderCard,
        skipOffstage: false,
      );
      expect(header, findsOneWidget);
      final headerEntries = _in(header, _details).evaluate().length;
      expect(_in(header, find.text(l10n.beaconDetailsSection)), findsNothing);
      await _revealAbout(tester);
      expect(
        (
          headerEntries,
          _details.evaluate().length,
          find.text(l10n.beaconDetailsSection).evaluate().length,
        ),
        (0, 0, 0),
      );
      final more = _in(_about, find.text('More'));
      expect(more, findsOneWidget);
      final ownerRoute = ModalRoute.of(tester.element(more))!;
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(ownerRoute.isCurrent, isTrue);
      expect(find.text(l10n.beaconDetailsSection), findsNothing);
      expect(_details, findsNothing);
    },
  );

  final base = beaconViewHarnessAuthorState().beacon;
  for (final (name, request) in [
    ('schedule', base.copyWith(endAt: DateTime.utc(2027, 5, 6, 21))),
    (
      'location',
      base.copyWith(
        coordinates: const Coordinates(lat: 51.5, long: -0.1),
        addressLabel: 'School courtyard, 42 Orchard Road',
      ),
    ),
    ('capability tags', base.copyWith(needs: const {'money'})),
    (
      'a picture',
      base.copyWith(
        images: const [ImageEntity(id: 'Igarden001', width: 800, height: 600)],
      ),
    ),
  ]) {
    testWidgets(
      'a Request with only $name has no Details entry for viewers or authors',
      (tester) async {
        expect(request.description, isEmpty);
        // Old requirement slugs alone are no longer Details content.
        expect(
          beaconViewHasDetailsContent(request),
          name != 'capability tags',
        );
        final label = find.text(
          lookupL10n(const Locale('en')).beaconDetailsSection,
        );
        for (final viewer in [true, false]) {
          await _pumpRequest(tester, request: request, viewer: viewer);
          final page = viewer
              ? find.byType(BeaconShowcaseSurface)
              : find.byType(BeaconNowSurface);
          expect(page, findsOneWidget);
          if (!viewer) {
            expect(
              find.byType(BeaconOperationalHeaderCard, skipOffstage: false),
              findsOneWidget,
            );
          }
          final scroll = tester
              .state<ScrollableState>(
                _in(page, find.byType(Scrollable)).first,
              )
              .position;
          // Scan the visible content through the end of the page. Do not rely
          // on an About section being mounted for a description-less Request.
          for (var step = 0; ; step++) {
            expect(_details, findsNothing);
            expect(label, findsNothing);
            if (scroll.extentAfter <= 1) break;
            expect(
              step,
              lessThan(20),
              reason: 'Finish inspecting the Request page',
            );
            scroll.jumpTo(scroll.pixels + scroll.extentAfter.clamp(0, 200));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }
}
