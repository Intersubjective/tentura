import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_definition_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart' show overviewGallery, overviewSituation;

const _title = 'Help carry the raised garden beds into the school courtyard';
const _address = 'School courtyard, 42 Orchard Road';
const _picture = ImageEntity(id: 'Igarden001', width: 800, height: 600);

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final size in [const Size(390, 844), const Size(1440, 900)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'The Request is named once at $size in ${brightness.name}',
        (
          tester,
        ) async {
          final author = beaconViewHarnessAuthorState();
          await pumpBeaconViewHarness(
            tester,
            size: size,
            brightness: brightness,
            beaconState: author.copyWith(
              beacon: author.beacon.copyWith(title: _title),
            ),
            threadsState: beaconViewHarnessThreadsState(),
          );

          expect(tester.takeException(), isNull);
          final bar = find.byType(TenturaTopBar);
          final phone = size.width == 390;
          if (!phone) {
            expectToolbarNamesRequest(_title);
            expect(requestDetailHeader, findsNothing);
            return;
          }
          expect(
            inside(bar, find.text(_title)),
            findsNothing,
            reason: 'The title stands once while Overview shows it',
          );
          expect(requestDetailHeader, findsOneWidget);
          final title = inside(requestDetailHeader, find.text(_title));
          final pill = requestStatusPill;
          expect(title, findsOneWidget);
          expect(inside(bar, pill), findsOneWidget);
          expect(pill, findsOneWidget);
          expect(
            inside(find.byType(TenturaTopBar), requestDetailHeader),
            findsNothing,
          );
          expect(
            tester.getRect(pill).bottom,
            lessThanOrEqualTo(tester.getTopLeft(title).dy),
          );
          final text = tester.widget<Text>(title);
          final context = tester.element(title);
          expect(Theme.of(context).brightness, brightness);
          expect(
            text.style,
            TenturaText.sectionTitle(context.tt.text),
          );
          expect(text.maxLines, isNull);
          expect(text.softWrap, isNot(false));
          final paragraph = tester.renderObject<RenderParagraph>(title);
          expect(
            paragraph
                .getBoxesForSelection(
                  const TextSelection(
                    baseOffset: 0,
                    extentOffset: _title.length,
                  ),
                )
                .map((box) => box.top)
                .toSet()
                .length,
            greaterThan(1),
          );
        },
      );
    }
  }

  for (final size in [kBeaconViewHarnessCompact, const Size(1440, 900)]) {
    testWidgets(
      'Old categories add no tags or line to the header at ${size.width.toInt()}px',
      (tester) async {
        final author = beaconViewHarnessAuthorState();
        final plain = author.copyWith(
          beacon: author.beacon.copyWith(title: _title),
        );
        final harness = await pumpBeaconViewHarness(
          tester,
          size: size,
          beaconState: plain,
          threadsState: beaconViewHarnessThreadsState(),
        );
        // On a wide window the toolbar names the Request, and a header with
        // nothing else to say is not there at all.
        final phone = size == kBeaconViewHarnessCompact;
        final header = phone ? tester.getSize(requestDetailHeader) : null;
        if (!phone) expect(requestDetailHeader, findsNothing);

        harnessSetBeaconViewState(
          harness.beaconViewCubit,
          plain.copyWith(
            beacon: plain.beacon.copyWith(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          inside(
            requestDetailHeader,
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'CapabilityRequirementTags',
            ),
          ),
          findsNothing,
        );
        if (phone) {
          expect(tester.getSize(requestDetailHeader), header);
          expect(
            inside(requestDetailHeader, find.text(_title)),
            findsOneWidget,
          );
          expect(requestStatusPill, findsOneWidget);
        } else {
          expect(requestDetailHeader, findsNothing);
          expectToolbarNamesRequest(_title);
        }

        harnessSetBeaconViewState(
          harness.beaconViewCubit,
          plain.copyWith(
            beacon: plain.beacon.copyWith(
              endAt: DateTime.utc(2027, 5, 6, 21),
              deadlineDate: DateTime.utc(2027, 5, 6),
              coordinates: const Coordinates(lat: 51.5, long: -0.1),
              addressLabel: _address,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          inside(
            requestDetailHeader,
            find.textContaining('May 6', findRichText: true),
          ),
          findsOneWidget,
        );
        final place = inside(requestDetailHeader, find.text(_address));
        expect(place, findsOneWidget);
        expect(
          find
              .ancestor(of: place, matching: find.byType(InkWell))
              .hitTestable(),
          findsOneWidget,
        );
        expect(
          inside(
            requestDetailHeader,
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'CapabilityRequirementTags',
            ),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Overview displays only supplied metadata, then a 16:9 photo strip',
    (tester) async {
      final author = beaconViewHarnessAuthorState();
      final filled = author.copyWith(
        beacon: author.beacon.copyWith(
          endAt: DateTime.utc(2027, 5, 6, 21),
          deadlineDate: DateTime.utc(2027, 5, 6),
          coordinates: const Coordinates(lat: 51.5, long: -0.1),
          addressLabel: _address,
          images: const [_picture],
        ),
      );
      final harness = await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: filled,
        threadsState: beaconViewHarnessThreadsState(),
      );

      final date = inside(
        requestDetailHeader,
        find.byIcon(Icons.event_outlined),
      );
      final place = inside(
        requestDetailHeader,
        find.byIcon(Icons.location_on_outlined),
      );
      final address = inside(requestDetailHeader, find.text(_address));
      final tags = inside(
        requestDetailHeader,
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'CapabilityRequirementTags',
        ),
      );
      expect(tags, findsNothing);
      final deadline = inside(
        requestDetailHeader,
        find.textContaining('May 6', findRichText: true),
      );
      expect(inside(requestDetailHeader, find.text('Money')), findsNothing);
      final gallery = overviewGallery;
      expect(
        inside(requestDetailHeader, find.byType(BeaconImageGallery)),
        findsNothing,
      );
      expect(
        tester.getRect(overviewSituation).bottom,
        lessThanOrEqualTo(tester.getTopLeft(gallery).dy),
      );
      final collage = inside(gallery, find.byType(TenturaPhotoCollage));
      expect(requestDetailHeader, findsOneWidget);
      expect(gallery, findsOneWidget);
      expect(collage, findsOneWidget);
      final aspect = inside(collage, find.byType(AspectRatio));
      expect(
        tester.widget<AspectRatio>(aspect).aspectRatio,
        closeTo(16 / 9, 0.001),
      );
      for (final metadata in [
        date,
        deadline,
        place,
        address,
      ]) {
        expect(metadata, findsOneWidget);
        expect(
          tester.getRect(metadata).bottom,
          lessThanOrEqualTo(tester.getTopLeft(collage).dy),
        );
      }

      // Keep an address label on the same Request but remove coordinates from
      // the viewer's projection. A label alone must never expose the place.
      harnessSetBeaconViewState(
        harness.beaconViewCubit,
        filled.copyWith(
          beacon: filled.beacon.copyWith(coordinates: null),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_address, findRichText: true), findsNothing);
      expect(place, findsNothing);
      expect(date, findsOneWidget);
      expect(collage, findsOneWidget);

      harnessSetBeaconViewState(harness.beaconViewCubit, author);
      await tester.pumpAndSettle();
      expect(
        inside(requestDetailHeader, find.text(author.beacon.title)),
        findsOneWidget,
      );
      for (final optional in [
        date,
        deadline,
        place,
        address,
        gallery,
        inside(requestDetailHeader, find.byType(TenturaPhotoCollage)),
      ]) {
        expect(optional, findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'The outsider showcase uses the same identity header and hides a withheld place',
    (tester) async {
      final author = beaconViewHarnessAuthorState();
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: author.copyWith(
          beacon: author.beacon.copyWith(
            accessLevel: BeaconAccessLevel.observer,
            addressLabel: _address,
          ),
          myProfile: const Profile(id: 'visitor', displayName: 'Visitor'),
          roomParticipants: const [],
        ),
        threadsState: beaconViewHarnessThreadsState(),
      );
      final showcase = find.byType(BeaconShowcaseSurface);
      expect(showcase, findsOneWidget);
      expect(requestDetailHeader, findsOneWidget);
      expect(inside(showcase, requestDetailHeader), findsOneWidget);
      expect(
        inside(requestDetailHeader, find.text(author.beacon.title)),
        findsOneWidget,
      );
      expect(
        inside(requestDetailHeader, find.byType(TenturaStatusPill)),
        findsNothing,
      );
      expect(requestStatusPill.hitTestable(), findsOneWidget);
      expect(find.text(_address, findRichText: true), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_AuthorAndStatus',
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'The Request Overview and definition use the same picture gallery',
    (tester) async {
      final author = beaconViewHarnessAuthorState();
      final beacon = author.beacon.copyWith(
        images: const [
          _picture,
          ImageEntity(id: 'Igarden002', width: 800, height: 600),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: ListView(
                children: [BeaconDefinitionBody(beacon: beacon)],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        inside(
          find.byType(BeaconDefinitionBody),
          find.byType(BeaconImageGallery),
        ),
        findsOneWidget,
      );

      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: author.copyWith(beacon: beacon),
        threadsState: beaconViewHarnessThreadsState(),
      );
      expect(requestDetailHeader, findsOneWidget);
      expect(overviewGallery, findsOneWidget);
      expect(
        inside(requestDetailHeader, find.byType(BeaconImageGallery)),
        findsNothing,
      );
    },
  );
}
