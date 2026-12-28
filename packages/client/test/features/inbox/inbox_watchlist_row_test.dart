import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_room_card_hints.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_watchlist_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/beacon_card_deadline.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/show_more_text.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/phone_surface.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/semantic_color_test_theme.dart';
import '../../support/typography_expectations.dart';

// The key belongs on the outer painted sheet surface, not on its route,
// barrier, header, or any of the scrollable content inside it.
const _detailsSheetSurfaceKey = ValueKey('beacon.details.sheet');

class _FakeProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

Future<void> _pumpRow(
  WidgetTester tester, {
  required InboxItem item,
  required Size logicalSize,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  bool isSelected = false,
  VoidCallback? onOpenBeacon,
}) async {
  await tester.pumpWidget(
    BlocProvider<ProfileCubit>.value(
      value: _FakeProfileCubit(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        theme: brightness == Brightness.dark
            ? TenturaTheme.dark()
            : TenturaTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: child ?? const SizedBox.shrink(),
        ),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: logicalSize, textScaler: textScaler),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: RepaintBoundary(
                  key: const Key("row"),
                  child: SizedBox(
                    width: logicalSize.width,
                    child: InboxWatchlistRow(
                      item: item,
                      isSelected: isSelected,
                      onOpenBeacon: onOpenBeacon ?? () {},
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const logicalSize = Size(360, 420);
  final at = DateTime.utc(2026, 6, 20, 12, 34);

  group('Request schedule display', () {
    for (final example in requestScheduleCases.where(
      (c) => c.watching != null,
    )) {
      testWidgets('Watching: ${example.name}', (tester) async {
        final beacon = example.applyTo(
          Beacon(
            id: 'watched-ladder',
            title: 'Borrow a ladder',
            author: const Profile(id: 'author', displayName: 'Alex River'),
            createdAt: DateTime.utc(2026, 3),
            updatedAt: DateTime.utc(2026, 3),
          ),
        );
        await withClock(
          Clock.fixed(example.now),
          () => _pumpRow(
            tester,
            item: InboxItem(
              beaconId: beacon.id,
              latestForwardAt: beacon.createdAt,
              status: InboxItemStatus.watching,
              beacon: beacon,
            ),
            logicalSize: logicalSize,
          ),
        );

        expect(find.text('Borrow a ladder'), findsOneWidget);
        final label = find.text(example.watching!, findRichText: true);
        expect(label, findsOneWidget);
        if (example.quiet) {
          final context = tester.element(label);
          expect(
            tester.renderObject<RenderParagraph>(label).text.style?.color,
            isNot(
              isIn([context.tt.danger, Theme.of(context).colorScheme.error]),
            ),
          );
          expect(
            find.text('Deadline passed', findRichText: true),
            findsNothing,
          );
        }
      });
    }
  });

  group('Existing semantic colors', () {
    testWidgets('a watched Request with enough help keeps its green status', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final row = BlocProvider<ProfileCubit>.value(
        value: _FakeProfileCubit(),
        child: InboxWatchlistRow(
          item: InboxItem(
            beaconId: 'watched',
            latestForwardAt: at,
            status: InboxItemStatus.watching,
            beacon: Beacon(
              id: 'watched',
              title: 'Принести лестницу',
              author: const Profile(id: 'author', displayName: 'Анна'),
              status: BeaconStatus.enoughHelp,
              createdAt: at,
              updatedAt: at,
            ),
          ),
          onOpenBeacon: () {},
          onTap: () {},
          onStopWatching: () {},
        ),
      );

      for (final (theme, good) in [
        (TenturaTheme.light(), const Color(0xFF047857)),
        (TenturaTheme.dark(), const Color(0xFF7DDB9E)),
      ]) {
        for (final variant in [theme, withRemappedSemanticColors(theme)]) {
          await pumpSemanticColorSurface(tester, variant, row);
          expect(find.text('Принести лестницу'), findsOneWidget);
          final status = find.text(
            l10n.coordinationEnoughHelp,
            findRichText: true,
          );
          expect(status, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(status);
          expect(paragraph.text.style?.color, good);
          expectNoSemanticColorSentinel(find.byType(InboxWatchlistRow));
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  for (final example in [
    (
      kind: BeaconKind.post,
      title: '',
      excerpt: 'The original Post text',
      authorName: 'Alex',
      expected: 'Alex shared a post',
    ),
    (
      kind: BeaconKind.request,
      title: 'Help with moving',
      excerpt: 'Ignore this excerpt',
      authorName: 'Alex',
      expected: 'Help with moving',
    ),
    (
      kind: BeaconKind.post,
      title: '',
      excerpt: '',
      authorName: 'Alex',
      expected: 'Alex shared a post',
    ),
    (
      kind: BeaconKind.post,
      title: '',
      excerpt: '   ',
      authorName: 'Alex',
      expected: 'Alex shared a post',
    ),
  ]) {
    testWidgets('dismissed ${example.kind.name} labels ${example.expected}', (
      tester,
    ) async {
      await _pumpRow(
        tester,
        logicalSize: logicalSize,
        item: InboxItem(
          beaconId: 'dismissed',
          latestForwardAt: at,
          status: InboxItemStatus.rejected,
          roomHints: InboxRoomCardHints(
            isRoomMember: false,
            roomUnreadCount: 0,
            postRootExcerpt: example.excerpt,
          ),
          beacon: Beacon(
            id: 'dismissed',
            kind: example.kind,
            title: example.title,
            author: Profile(id: 'auth', displayName: example.authorName),
            createdAt: at,
            updatedAt: at,
          ),
        ),
      );
      expect(find.text(example.expected), findsOneWidget);
      final label = tester.widget<Text>(find.text(example.expected));
      expect(label.maxLines, 2);
      expect(label.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dismissed row shows the owner their private note', (
    tester,
  ) async {
    await _pumpRow(
      tester,
      logicalSize: logicalSize,
      item: InboxItem(
        beaconId: 'b-private',
        latestForwardAt: at,
        status: InboxItemStatus.rejected,
        privateNote: 'Only I can see this note',
        beacon: Beacon(
          id: 'b-private',
          title: 'Request',
          author: const Profile(id: 'auth', displayName: 'Alex'),
          createdAt: at,
          updatedAt: at,
        ),
      ),
    );
    expect(find.text('Only I can see this note'), findsOneWidget);
  });

  group('old categories on a watched Request', () {
    final words = RegExp('software|transport', caseSensitive: false);

    InboxItem watched({Set<String> needs = const {}, String description = ''}) {
      final beacon = Beacon(
        id: 'watched-categories',
        title: 'Borrow a ladder',
        description: description,
        needs: needs,
        author: const Profile(id: 'author', displayName: 'Alex River'),
        createdAt: at,
        updatedAt: at,
      );
      return InboxItem(
        beaconId: beacon.id,
        latestForwardAt: at,
        status: InboxItemStatus.watching,
        beacon: beacon,
      );
    }

    void expectNoCategory() {
      expect(find.textContaining(words, findRichText: true), findsNothing);
      expect(find.byIcon(CapabilityTag.software.icon), findsNothing);
      expect(find.byIcon(CapabilityTag.transport.icon), findsNothing);
    }

    testWidgets('leave no strip and no gap on the row', (tester) async {
      const size = Size(375, 667);
      await _pumpRow(tester, item: watched(), logicalSize: size);
      final plain = tester.getSize(find.byType(InboxWatchlistRow));

      await _pumpRow(
        tester,
        item: watched(needs: const {'software', 'transport'}),
        logicalSize: size,
      );
      expectNoCategory();
      expect(tester.getSize(find.byType(InboxWatchlistRow)), plain);
    });

    testWidgets('alone do not offer Details', (tester) async {
      await _pumpRow(
        tester,
        item: watched(needs: const {'software'}),
        logicalSize: logicalSize,
      );
      expect(find.byKey(TestIds.key(TestIds.beaconDetailsOpen)), findsNothing);
    });

    testWidgets('are left out of Details, above the description too', (
      tester,
    ) async {
      const description = 'Bring a folding ladder to the north entrance.';
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(375, 667);
      addTearDown(tester.view.reset);

      Future<double> openAndMeasure(Set<String> needs) async {
        await _pumpRow(
          tester,
          item: watched(needs: needs, description: description),
          logicalSize: const Size(375, 667),
        );
        await tester.tap(
          find.byKey(TestIds.key(TestIds.beaconDetailsOpen)),
        );
        await tester.pumpAndSettle();
        expect(find.text(description, findRichText: true), findsOneWidget);
        expectNoCategory();
        final gap =
            tester.getTopLeft(find.text(description, findRichText: true)).dy -
            tester.getBottomLeft(find.byType(TenturaSheetHeader)).dy;
        await tester.tap(find.byType(TenturaDismissButton));
        await tester.pumpAndSettle();
        return gap;
      }

      final plain = await openAndMeasure(const {});
      expect(await openAndMeasure(const {'software'}), plain);
    });
  });

  testWidgets('empty details content omits Details row', (tester) async {
    final beacon = Beacon(
      id: 'b-empty',
      title: 'No description',
      author: const Profile(id: 'auth', displayName: 'Alex River'),
      createdAt: at,
      updatedAt: at,
    );
    final item = InboxItem(
      beaconId: beacon.id,
      latestForwardAt: at,
      beacon: beacon,
    );

    await _pumpRow(
      tester,
      item: item,
      logicalSize: const Size(360, 240),
    );

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(find.byType(ShowMoreText), findsNothing);
    expect(find.text(l10n.beaconDetailsSection), findsNothing);
    expect(find.byKey(TestIds.key(TestIds.beaconDetailsOpen)), findsNothing);
  });

  testWidgets('description is replaced by Details and opens the sheet', (
    tester,
  ) async {
    const description =
        'Need two people tomorrow morning to help carry a piano.';
    final beacon = Beacon(
      id: 'b-details',
      title: 'Help needed',
      description: description,
      author: const Profile(id: 'auth', displayName: 'Alex River'),
      createdAt: at,
      updatedAt: at.add(const Duration(hours: 3)),
    );
    final item = InboxItem(
      beaconId: beacon.id,
      latestForwardAt: at,
      beacon: beacon,
    );

    var opened = 0;
    await _pumpRow(
      tester,
      item: item,
      logicalSize: const Size(360, 360),
      onOpenBeacon: () => opened++,
    );

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(find.byType(ShowMoreText), findsNothing);
    expect(find.text(description), findsNothing);
    expect(find.text(l10n.beaconDetailsSection), findsOneWidget);
    expect(find.textContaining('updated'), findsNothing);

    await tester.tap(find.text(l10n.beaconDetailsSection));
    await tester.pumpAndSettle();

    expect(find.text(description), findsOneWidget);
    expect(opened, 0);
  });

  group('Request Details sheet from Watching', () {
    setUpAll(loadBundledBodyFont);
    for (final (size, compact, locale, scale) in [
      (const Size(390, 844), true, const Locale('en'), 1.0),
      (const Size(1440, 900), false, const Locale('en'), 1.0),
      (kPhoneSurface, true, const Locale('ru'), 1.3),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '${size.width.toInt()}px ${locale.languageCode} ${brightness.name}: '
          'opens a dismissible ${compact ? 'bottom' : 'end-edge'} Details sheet',
          (tester) async {
            tester.view
              ..devicePixelRatio = 1
              ..physicalSize = size;
            addTearDown(tester.view.reset);
            final description = locale.languageCode == 'ru'
                ? 'Принесите складную лестницу к северному входу.'
                : 'Bring a folding ladder to the north entrance.';
            final beacon = Beacon(
              id: 'watching-details',
              title: 'Help set up the hall',
              author: const Profile(id: 'author', displayName: 'Alex River'),
              description: description,
              createdAt: at,
              updatedAt: at,
            );
            await _pumpRow(
              tester,
              item: InboxItem(
                beaconId: beacon.id,
                latestForwardAt: at,
                status: InboxItemStatus.watching,
                beacon: beacon,
              ),
              logicalSize: size,
              brightness: brightness,
              locale: locale,
              textScaler: TextScaler.linear(scale),
            );
            final entry = find.byKey(TestIds.key(TestIds.beaconDetailsOpen));
            final content = find.text(description);
            expect(entry, findsOneWidget);
            expect(content, findsNothing);
            await tester.tap(entry);
            await tester.pumpAndSettle();
            expect(content, findsOneWidget);
            expect(tester.takeException(), isNull);

            final header = find.byType(TenturaSheetHeader);
            final close = find.descendant(
              of: header,
              matching: find.byType(TenturaDismissButton),
            );
            expect(close, findsOneWidget);
            final surface = find.byKey(_detailsSheetSurfaceKey);
            expect(surface, findsOneWidget);
            expect(find.byType(BeaconSurfaceTabs), findsNothing);
            expect(
              find.descendant(
                of: surface,
                matching: find.bySubtype<FilledButton>(),
              ),
              findsNothing,
            );
            expect(
              find.descendant(of: surface, matching: header),
              findsOneWidget,
            );
            expect(
              find.descendant(of: surface, matching: content),
              findsOneWidget,
            );
            final rect = tester.getRect(surface);
            if (compact) {
              expect(rect.bottom, closeTo(size.height, 0.1));
              expect(rect.top, greaterThan(0));
            } else {
              expect(rect.right, closeTo(size.width, 0.1));
              expect(rect.left, greaterThan(0));
            }
            expect(
              find.descendant(
                of: header,
                matching: find.text(
                  lookupL10n(locale).beaconDetailsSection,
                ),
              ),
              findsOneWidget,
            );
            await tester.tap(close);
            await tester.pumpAndSettle();
            expect(content, findsNothing);
            expect(header, findsNothing);
            expect(surface, findsNothing);
            expect(tester.takeException(), isNull);
            expect(entry, findsOneWidget);
          },
        );
      }
    }
  });

  // The retired tile's forward fold is not replaced: neither Watching nor
  // Rejected ever showed it (both passed `showProvenance: false`), and its
  // note content lives on the For You forward mini-card — see
  // `request_attention_card_test.dart`. What the fold did host and this row
  // still needs is the calendar deadline line.
  testWidgets('the deadline line survives the fold that hosted it', (
    tester,
  ) async {
    final beacon = Beacon(
      id: 'b-deadline',
      title: 'With a deadline',
      author: const Profile(id: 'auth', displayName: 'Alex River'),
      createdAt: at,
      updatedAt: at,
      endAt: at.add(const Duration(days: 3)),
    );
    final item = InboxItem(
      beaconId: beacon.id,
      latestForwardAt: at,
      beacon: beacon,
    );

    await _pumpRow(tester, item: item, logicalSize: const Size(360, 320));

    final l10n = await L10n.delegate.load(const Locale('en'));
    final expected = beaconCardCalendarDeadlineStatus(
      l10n,
      beacon.endAt,
      startAt: beacon.startAt,
    );
    expect(expected, isNotNull);
    expect(find.text(expected!.text), findsOneWidget);
    expect(find.text('Forwarded to me'), findsNothing);
  });
}
