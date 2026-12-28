import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

import '../../features/my_work/requests_title_test_support.dart';
import '../../support/request_cover_fixture.dart';

Widget _harness(Widget child) => MaterialApp(
  theme: TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

BeaconRequestPreviewData _data({
  List<Profile> helpers = const [],
  int helperCount = 0,
  String? description,
}) => BeaconRequestPreviewData(
  beaconId: 'child-1',
  title: 'Need a ladder',
  author: const Profile(id: 'author-1', displayName: 'Alice'),
  admittedHelpers: helpers,
  admittedHelperCount: helperCount,
  status: BeaconStatus.open,
  phaseStatus: const BeaconPhaseStatusPresentation(
    slot1: 'Open',
    slot1Tone: TenturaTone.neutral,
  ),
  description: description,
  coverSource: BeaconCoverSource.photo,
);

// Exercise the real Requests caller for the tile and title tests, so they can
// check the rendered card even before the opt-in parameters exist.
Future<Finder> _mountActiveRequest(
  WidgetTester tester, {
  String title = 'Need a ladder',
  String? coverImageId,
  String? category,
  CoverIcon? heroIcon,
  CoverColor? heroColor,
  Size size = requestsPhone,
}) async {
  final loaded = loadedRequests(inProgress: 1);
  final vm = loaded.nonArchivedCards.single;
  if (coverImageId != null) await cacheRequestCover(vm.beacon.author.id);
  final desk = stubRequestsDesk(
    loaded.copyWith(
      nonArchivedCards: [
        vm.copyWith(
          beacon: vm.beacon.copyWith(
            title: title,
            coverImageId: coverImageId,
            heroIcon: heroIcon,
            heroColor: heroColor,
          ),
        ),
      ],
    ),
  );
  await mountRequests(tester, desk, size: size);
  await tester.pumpAndSettle();
  final card = find.ancestor(
    of: find.text(title),
    matching: find.byType(BeaconCardShell),
  );
  expect(card, findsOneWidget);
  final identity = descendantOf(
    card,
    find.byType(BeaconRequestPreviewIdentity),
  );
  expect(identity, findsOneWidget);
  return identity;
}

void _expectEyebrow(WidgetTester tester, String label) {
  final eyebrow = find.text(label, findRichText: true);
  expect(eyebrow, findsOneWidget);
  expect(
    tester.getBottomLeft(eyebrow).dy,
    lessThanOrEqualTo(tester.getTopLeft(find.text('Need a ladder')).dy),
  );
  final actual = tester.renderObject<RenderParagraph>(eyebrow).text.style!;
  final expected = TenturaText.eyebrow(actual.color!);
  expect(actual.fontVariations, orderedEquals(expected.fontVariations!));
  expect(
    (
      actual.fontFamily,
      actual.fontSize,
      actual.fontWeight,
      actual.height,
      actual.letterSpacing,
    ),
    (
      expected.fontFamily,
      expected.fontSize,
      expected.fontWeight,
      expected.height,
      expected.letterSpacing,
    ),
  );
}

void main() {
  testWidgets('a compact card draws the chosen icon, not an old category', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        Builder(
          builder: (context) => BeaconRequestPreviewIdentity(
            data: BeaconRequestPreviewData.fromBeacon(
              L10n.of(context)!,
              Beacon.empty.copyWith(
                id: 'ladder',
                title: 'Need a ladder',
                heroIcon: CoverIcon.heart,
                heroColor: CoverColor.green,
              ),
              now: DateTime.utc(2026, 6, 30),
            ),
            currentUserId: 'viewer',
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.byIcon(Icons.directions_car_rounded), findsNothing);
    expect(find.byIcon(Icons.campaign_outlined), findsNothing);
  });

  group('Requests preview and logistics', () {
    setUpRequestsTitleTests();
    testWidgets('status becomes a sentence-case eyebrow above the title', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          BeaconRequestPreviewIdentity(
            data: _data(),
            currentUserId: 'viewer',
            statusAsEyebrow: true,
          ),
        ),
      );
      _expectEyebrow(tester, 'Open');
    });

    testWidgets('explicit eyebrow is uppercase above the title', (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          BeaconRequestPreviewIdentity(
            data: _data(),
            currentUserId: 'viewer',
            eyebrow: 'Offer to review',
          ),
        ),
      );
      _expectEyebrow(tester, 'OFFER TO REVIEW');
    });

    testWidgets(
      'a long title uses card title type and truncates at two lines',
      (
        tester,
      ) async {
        const title =
            'Need a ladder to reach the loft above the community hall '
            'before the volunteers arrive on Saturday morning';
        final identity = await _mountActiveRequest(
          tester,
          title: title,
          size: const Size(340, 844),
        );

        final label = descendantOf(identity, find.text(title));
        expect(label, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(label);
        final actual = paragraph.text.style!;
        final expected = TenturaText.cardTitle(actual.color!);
        expect(actual.fontVariations, orderedEquals(expected.fontVariations!));
        expect(paragraph.maxLines, 2);
        expect(paragraph.overflow, TextOverflow.ellipsis);
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(
          (
            actual.fontFamily,
            actual.fontSize,
            actual.fontWeight,
            actual.height,
          ),
          (
            expected.fontFamily,
            expected.fontSize,
            expected.fontWeight,
            expected.height,
          ),
        );
      },
    );

    testWidgets('a cover fills the compact media slot with one rounded photo '
        'instead of a category', (
      tester,
    ) async {
      final identity = await _mountActiveRequest(
        tester,
        category: 'physical_help',
        coverImageId: requestCoverId,
      );
      final photo = descendantOf(identity, find.byType(TenturaPhoto));
      expect(photo, findsOneWidget);
      final slot = tester.element(photo).tt.compactMediaSlotSize;
      expect(slot, 56);
      expect(tester.getSize(photo), Size.square(slot));
      expect(tester.widget<TenturaPhoto>(photo).radius, TenturaRadii.thumbnail);
      expect(
        descendantOf(
          identity,
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
          ),
        ),
        findsNothing,
      );
    });

    testWidgets(
      'an old category without a photo or choice yields one neutral tile',
      (
        tester,
      ) async {
        final identity = await _mountActiveRequest(
          tester,
          category: 'physical_help',
        );
        final glyph = descendantOf(
          identity,
          find.byType(BeaconIdentityNeutralGlyph),
        );
        expect(glyph, findsOneWidget);
        expect(
          tester.getSize(glyph),
          Size.square(tester.element(glyph).tt.categoryTileSize),
        );
        expect(descendantOf(identity, find.byType(TenturaPhoto)), findsNothing);
        expect(
          descendantOf(
            identity,
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
            ),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('a chosen icon without a photo replaces the neutral tile', (
      tester,
    ) async {
      final identity = await _mountActiveRequest(
        tester,
        category: 'physical_help',
        heroIcon: CoverIcon.heart,
        heroColor: CoverColor.green,
      );
      expect(
        descendantOf(identity, find.byIcon(Icons.favorite)),
        findsOneWidget,
      );
      expect(
        descendantOf(identity, find.byIcon(Icons.campaign_outlined)),
        findsNothing,
      );
      expect(
        descendantOf(
          identity,
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
          ),
        ),
        findsNothing,
      );
    });
  });

  testWidgets('names the author once, helpers only in the face pile', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        BeaconRequestPreviewIdentity(
          data: _data(
            helpers: const [
              Profile(id: 'helper-1', displayName: 'Bob'),
            ],
            helperCount: 1,
            description: 'Two line description body that should appear',
          ),
          currentUserId: 'viewer',
          showDescription: true,
        ),
      ),
    );

    expect(find.text('Need a ladder'), findsOneWidget);
    expect(find.text('By Alice'), findsOneWidget);
    // The helper is in the face pile; a «With Bob» line would repeat it.
    expect(find.textContaining('With '), findsNothing);
    expect(
      find.text('Two line description body that should appear'),
      findsOneWidget,
    );
    expect(find.byType(OverlappingPeopleAvatars), findsOneWidget);
  });

  testWidgets('zero helpers omits helper name line', (tester) async {
    await tester.pumpWidget(
      _harness(
        BeaconRequestPreviewIdentity(
          data: _data(),
          currentUserId: 'viewer',
        ),
      ),
    );

    expect(find.text('By Alice'), findsOneWidget);
    expect(find.textContaining('With '), findsNothing);
  });

  testWidgets(
    "the viewer's child Request keeps its starred avatar without a byline",
    (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          BeaconRequestPreviewIdentity(
            data: _data(description: 'Ask the neighbours first.'),
            currentUserId: 'author-1',
            showDescription: true,
          ),
        ),
      );

      // The child card uses the default identity, not the Requests list mode.
      expect(find.text('Ask the neighbours first.'), findsOneWidget);
      expect(find.textContaining('By '), findsNothing);
      final pile = find.byType(BeaconInvolvedPeopleFacePile);
      expect(pile, findsOneWidget);
      expect(
        find.descendant(
          of: pile,
          matching: find.byType(ProfileAuthorStarBadge),
        ),
        findsOneWidget,
      );
      final avatar = find.descendant(
        of: pile,
        matching: find.byType(TenturaAvatar),
      );
      expect(tester.widget<TenturaAvatar>(avatar).isSelf, isTrue);
    },
  );

  testWidgets('desk and child share the same identity widget type', (
    tester,
  ) async {
    // Regression guard: both surfaces must compose BeaconRequestPreviewIdentity
    // rather than diverging private card subclasses.
    await tester.pumpWidget(
      _harness(
        Column(
          children: [
            BeaconRequestPreviewIdentity(
              data: _data(),
              currentUserId: 'viewer',
              trailing: const Icon(Icons.more_vert),
            ),
            BeaconRequestPreviewIdentity(
              data: _data(description: 'Snippet'),
              currentUserId: 'viewer',
              showDescription: true,
            ),
          ],
        ),
      ),
    );

    expect(find.byType(BeaconRequestPreviewIdentity), findsNWidgets(2));
    expect(find.text('Need a ladder'), findsNWidgets(2));
  });
}
