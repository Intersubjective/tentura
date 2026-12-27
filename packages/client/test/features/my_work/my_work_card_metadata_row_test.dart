import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/design_system/tentura_icons.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/coordination_responsibility.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_last_event.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_card_metadata_row.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_last_event_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_compact_metadata_strip.dart';
import 'package:tentura/ui/widget/beacon_hud_metadata_table.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

import '../../support/typography_expectations.dart';
import 'requests_title_test_support.dart';

MyWorkCardViewModel _viewModel(Beacon beacon) => MyWorkCardViewModel(
  beaconId: beacon.id,
  role: MyWorkCardRole.authored,
  kind: MyWorkCardKind.authoredActive,
  beacon: beacon,
);

const _schedule = 'Jun 15 – Jun 17';
const _address = 'Museumplein 6, Amsterdam';
final _event = Beacon.empty.copyWith(
  id: 'museum-visit',
  author: const Profile(id: 'viewer', displayName: 'Owner'),
  startAt: DateTime(2026, 6, 15, 12),
  endAt: DateTime(2026, 6, 17, 12),
);
final _place = _event.copyWith(
  startAt: null,
  endAt: null,
  coordinates: const Coordinates(lat: 52.358, long: 4.881),
  addressLabel: _address,
);
final _calendar = find.byIcon(Icons.event_outlined);
final _pin = find.byIcon(TenturaIcons.location);
const _start = ValueKey('above logistics');
const _end = ValueKey('below logistics');

Future<void> _pumpLogistics(
  WidgetTester tester,
  Beacon beacon, {
  Size size = const Size(1440, 900),
  Brightness brightness = Brightness.light,
  double width = 520,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await withClock(Clock.fixed(DateTime(2026, 6, 1, 12)), () async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: brightness == Brightness.light
            ? TenturaTheme.light()
            : TenturaTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(key: _start, height: 1),
                  MyWorkCardMetadataRow(
                    beacon: beacon,
                    viewModel: _viewModel(beacon),
                    currentUserId: 'viewer',
                    hidePeople: true,
                    hideYou: true,
                  ),
                  const SizedBox(key: _end, height: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  });
  expect(tester.takeException(), isNull);
}

Rect _expectItem(WidgetTester tester, Finder icon, String text) {
  final label = find.text(text);
  expect(label, findsOneWidget);
  expect(icon, findsOneWidget);
  final textRect = tester.getRect(label);
  final iconRect = tester.getRect(icon);
  expect(iconRect.right, lessThanOrEqualTo(textRect.left));
  expect(iconRect.center.dy, closeTo(textRect.center.dy, 5));
  expect(
    tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
    isFalse,
  );
  return textRect.expandToInclude(iconRect);
}

void main() {
  group('Requests preview and logistics', () {
    setUpAll(loadBundledBodyFont);

    group('Scheduled Requests in the list', () {
      setUpRequestsTitleTests();
      testWidgets('Both event dates appear above a flush-left next step', (
        tester,
      ) async {
        const step = 'Reserve tickets';
        final event = _event.copyWith(
          title: 'Museum visit',
          author: const Profile(
            id: requestsTestViewerId,
            displayName: requestsTestViewerName,
          ),
          status: BeaconStatus.open,
        );
        await withClock(Clock.fixed(DateTime(2026, 6, 1, 12)), () async {
          final card = await mountAuthoredRequest(
            tester,
            event,
            currentLine: step,
          );
          final dates = descendantOf(card, find.text(_schedule));
          expect(dates, findsOneWidget);
          expect(descendantOf(card, _calendar), findsOneWidget);
          expect(
            descendantOf(card, find.byIcon(Icons.timer_outlined)),
            findsNothing,
          );
          final flag = descendantOf(card, find.byIcon(BeaconHudRowIcons.now));
          final keyline = requestTitleKeyline(tester, card);
          expect(
            tester.getTopLeft(descendantOf(card, find.textContaining(step))).dx,
            closeTo(keyline + 28, .5),
          );
          expect(tester.getTopLeft(flag).dx, closeTo(keyline, .5));
          expect(
            tester.getTopLeft(flag).dy,
            greaterThan(tester.getBottomLeft(dates).dy),
          );
        });
      });
    });

    for (final brightness in Brightness.values) {
      for (final (size, width, wraps, device) in [
        (const Size(390, 844), 250.0, true, 'phone'),
        (const Size(1440, 900), 520.0, false, 'desktop'),
      ]) {
        testWidgets(
          'schedule then stored place on $device in ${brightness.name}',
          (
            tester,
          ) async {
            await _pumpLogistics(
              tester,
              _event.copyWith(
                coordinates: _place.coordinates,
                addressLabel: _address,
                description: 'Meet at noon',
              ),
              size: size,
              brightness: brightness,
              width: width,
            );
            final schedule = _expectItem(tester, _calendar, _schedule);
            final place = _expectItem(tester, _pin, _address);
            if (wraps) {
              expect(place.top, greaterThanOrEqualTo(schedule.bottom));
            } else {
              expect(place.center.dy, closeTo(schedule.center.dy, 5));
              expect(place.left, greaterThan(schedule.right));
            }
          },
        );
      }
    }

    testWidgets('only schedule or only place shows just its icon and text', (
      tester,
    ) async {
      await _pumpLogistics(tester, _event);
      _expectItem(tester, _calendar, _schedule);
      expect(_pin, findsNothing);
      expect(find.text(_address), findsNothing);

      await _pumpLogistics(tester, _place);
      _expectItem(tester, _pin, _address);
      expect(_calendar, findsNothing);
      expect(find.text(_schedule), findsNothing);
    });

    testWidgets(
      'description prose does not create logistics or consume space',
      (
        tester,
      ) async {
        await _pumpLogistics(
          tester,
          _place.copyWith(
            coordinates: null,
            addressLabel: null,
            description: 'Meet at noon',
          ),
        );
        expect(_pin, findsNothing);
        expect(_calendar, findsNothing);
        expect(find.textContaining('noon'), findsNothing);
        expect(
          tester.getTopLeft(find.byKey(_end)).dy,
          tester.getBottomLeft(find.byKey(_start)).dy,
        );
      },
    );

    for (final (first, second) in [
      ('ladders', 'tools'),
      ('tools', 'ladders'),
    ]) {
      testWidgets(
        'only $first follows schedule and place when it comes first',
        (
          tester,
        ) async {
          final tags = {first, second};
          await _pumpLogistics(
            tester,
            _event.copyWith(
              coordinates: _place.coordinates,
              addressLabel: _address,
              tags: tags,
            ),
          );
          final tag = find.text('#$first', findRichText: true);
          expect(tag, findsOneWidget);
          expect(find.textContaining(second, findRichText: true), findsNothing);
          final schedule = _expectItem(tester, _calendar, _schedule);
          final place = _expectItem(tester, _pin, _address);
          expect(place.left, greaterThan(schedule.right));
          expect(tester.getTopLeft(tag).dx, greaterThan(place.right));

          await _pumpLogistics(
            tester,
            _place.copyWith(
              coordinates: null,
              addressLabel: null,
              tags: tags,
            ),
          );
          expect(tag, findsOneWidget);
          expect(find.textContaining(second, findRichText: true), findsNothing);
          expect(_calendar, findsNothing);
          expect(_pin, findsNothing);
        },
      );
    }
  });

  testWidgets('bare people strip accepts less than one avatar width', (
    tester,
  ) async {
    final beacon = Beacon.empty.copyWith(
      id: 'b-narrow-pile',
      author: const Profile(id: 'a1', displayName: 'Alice'),
      helpOfferCount: 1,
      helpOfferUsers: const [Profile(id: 'h1', displayName: 'Bob')],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 21,
              child: BeaconCompactMetadataStrip(
                beacon: beacon,
                involvedProfiles: beacon.helpOfferUsers,
                currentUserId: 'viewer',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(BeaconCompactMetadataStrip)).width,
      21,
    );
    expect(find.byType(OverlappingPeopleAvatars), findsOneWidget);
  });

  testWidgets('metadata row renders stored address label for a location', (
    tester,
  ) async {
    final beacon = Beacon.empty.copyWith(
      id: 'b-address',
      author: const Profile(id: 'a1', displayName: 'Alice'),
      coordinates: const Coordinates(lat: 52.358, long: 4.881),
      addressLabel: 'Museumplein 6, Amsterdam',
      createdAt: DateTime(2026, 6, 10, 9),
      updatedAt: DateTime(2026, 6, 10, 10),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(480, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 480,
                child: MyWorkCardMetadataRow(
                  beacon: beacon,
                  viewModel: _viewModel(beacon),
                  currentUserId: 'viewer',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Museumplein 6, Amsterdam'), findsOneWidget);
    expect(find.text('Location set'), findsNothing);
  });

  testWidgets('metadata row shows NOW icon above YOU icon', (tester) async {
    final beacon = Beacon.empty.copyWith(
      id: 'b-now',
      author: const Profile(id: 'a1', displayName: 'Alice'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: MyWorkCardMetadataRow(
                  beacon: beacon,
                  viewModel: _viewModel(beacon).copyWith(
                    roomCurrentLine: 'Pick up supplies at noon',
                    youResponsibility: CoordinationResponsibility(
                      beaconId: beacon.id,
                    ),
                  ),
                  currentUserId: 'viewer',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('NOW'), findsNothing);
    expect(find.text('YOU'), findsNothing);
    expect(find.text('Next: Pick up supplies at noon'), findsOneWidget);
    expect(find.byIcon(BeaconHudRowIcons.now), findsOneWidget);
    expect(find.byIcon(BeaconHudRowIcons.you), findsOneWidget);

    final nowX = tester.getTopLeft(find.byIcon(BeaconHudRowIcons.now)).dx;
    final youX = tester.getTopLeft(find.byIcon(BeaconHudRowIcons.you)).dx;
    expect(nowX, youX);
  });

  testWidgets('hidden YOU row omitted on compact width with empty obligation', (
    tester,
  ) async {
    final beacon = Beacon.empty.copyWith(
      id: 'b-hidden-you',
      author: const Profile(id: 'a1', displayName: 'Alice'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(300, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: MyWorkCardMetadataRow(
                  beacon: beacon,
                  viewModel: _viewModel(beacon).copyWith(
                    youResponsibility: CoordinationResponsibility(
                      beaconId: beacon.id,
                    ),
                  ),
                  currentUserId: 'viewer',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(BeaconHudRowIcons.you), findsNothing);
    expect(find.byType(BeaconHudMetadataTable), findsOneWidget);
  });

  testWidgets(
    'metadata strip keeps schedule and location on one row when narrow',
    (tester) async {
      final beacon = Beacon.empty.copyWith(
        id: 'b2',
        author: const Profile(id: 'a1', displayName: 'Alice'),
        helpOfferCount: 3,
        helpOfferUsers: const [
          Profile(id: 'h1', displayName: 'Bob'),
          Profile(id: 'h2', displayName: 'Carol'),
          Profile(id: 'h3', displayName: 'Dan'),
        ],
        startAt: DateTime.utc(2099, 5, 18, 12),
        endAt: DateTime.utc(2099, 5, 20, 12),
        coordinates: const Coordinates(lat: 52.52, long: 13.405),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('en'),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(300, 800)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  // The compact strip keeps one run; Requests logistics wrap.
                  child: BeaconCompactMetadataStrip(
                    beacon: beacon,
                    involvedProfiles: const [],
                    currentUserId: 'viewer',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Wrap), findsNothing);

      final strip = find.byType(BeaconCompactMetadataStrip);
      final pileRect = tester.getRect(
        find.descendant(
          of: strip,
          matching: find.byType(OverlappingPeopleAvatars),
        ),
      );
      final scheduleRect = tester.getRect(
        find.descendant(
          of: strip,
          matching: find.byIcon(Icons.event_outlined),
        ),
      );
      final locationRect = tester.getRect(
        find.descendant(
          of: strip,
          matching: find.byIcon(TenturaIcons.location),
        ),
      );

      expect(scheduleRect.left, greaterThanOrEqualTo(pileRect.right));
      expect(locationRect.center.dx, greaterThan(scheduleRect.center.dx));
      // Same horizontal run — pin must not drop below the schedule line.
      expect(
        (locationRect.center.dy - scheduleRect.center.dy).abs(),
        lessThan(8),
      );
    },
  );
  testWidgets('finished beacon hides NOW, YOU, and last-event rows', (
    tester,
  ) async {
    const authorId = 'author1';
    final beacon = Beacon.empty.copyWith(
      id: 'b-finished',
      status: BeaconStatus.closed,
      author: const Profile(id: authorId, displayName: 'Alice Author'),
      helpOfferCount: 1,
      helpOfferUsers: const [Profile(id: 'h1', displayName: 'Bob')],
      startAt: DateTime.utc(2099, 6, 20, 12),
      endAt: DateTime.utc(2099, 6, 25, 12),
      coordinates: const Coordinates(lat: 52.52, long: 13.405),
    );
    final last = MyWorkLastEvent(
      event: BeaconActivityEvent(
        id: 'e1',
        beaconId: beacon.id,
        visibility: 0,
        type: BeaconActivityEventTypeBits.beaconPublished,
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
        actorId: authorId,
      ),
      actor: const Profile(id: authorId, displayName: 'Alice Author'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: MyWorkCardMetadataRow(
                  beacon: beacon,
                  viewModel: MyWorkCardViewModel(
                    beaconId: beacon.id,
                    role: MyWorkCardRole.authored,
                    kind: MyWorkCardKind.authoredFinished,
                    beacon: beacon,
                    roomCurrentLine: 'Pick up supplies at noon',
                    youResponsibility: CoordinationResponsibility(
                      beaconId: beacon.id,
                    ),
                    lastActivityEvent: last,
                  ),
                  currentUserId: 'viewer',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BeaconCompactMetadataStrip), findsOneWidget);
    expect(find.byIcon(BeaconHudRowIcons.now), findsNothing);
    expect(find.byIcon(BeaconHudRowIcons.you), findsNothing);
    expect(find.byIcon(BeaconHudRowIcons.lastEvent), findsNothing);
    expect(find.byType(MyWorkLastEventBody), findsNothing);
    expect(find.text('Pick up supplies at noon'), findsNothing);
  });

  testWidgets('authored enoughHelp with unanswered offers shows review line', (
    tester,
  ) async {
    final beacon = Beacon.empty.copyWith(
      id: 'b-review-offers',
      status: BeaconStatus.enoughHelp,
      author: const Profile(id: 'viewer', displayName: 'Alice'),
      helpOfferCount: 2,
      unansweredHelpOfferCount: 2,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: MyWorkCardMetadataRow(
                  beacon: beacon,
                  viewModel: _viewModel(beacon),
                  currentUserId: 'viewer',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(BeaconHudRowIcons.you), findsOneWidget);
    expect(find.text('Review 2 offers'), findsOneWidget);
  });

  testWidgets(
    'authored enoughHelp with help offers but zero unanswered shows no open items',
    (tester) async {
      final beacon = Beacon.empty.copyWith(
        id: 'b-all-reviewed',
        status: BeaconStatus.enoughHelp,
        author: const Profile(id: 'viewer', displayName: 'Alice'),
        helpOfferCount: 2,
        unansweredHelpOfferCount: 0,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('en'),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: MyWorkCardMetadataRow(
                    beacon: beacon,
                    viewModel: _viewModel(beacon).copyWith(
                      youResponsibility: CoordinationResponsibility(
                        beaconId: beacon.id,
                      ),
                    ),
                    currentUserId: 'viewer',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(BeaconHudRowIcons.you), findsOneWidget);
      expect(find.text('No open items'), findsOneWidget);
      expect(find.textContaining('Review'), findsNothing);
    },
  );

  testWidgets(
    'help-offered without room obligations still shows awaiting author',
    (
      tester,
    ) async {
      final beacon = Beacon.empty.copyWith(
        id: 'b-help-await',
        status: BeaconStatus.enoughHelp,
        author: const Profile(id: 'author', displayName: 'Author'),
        helpOfferCount: 1,
      );
      final viewModel = MyWorkCardViewModel(
        beaconId: beacon.id,
        role: MyWorkCardRole.helpOffered,
        kind: MyWorkCardKind.helpOfferedActive,
        beacon: beacon,
        offerHelpMessage: 'I can help',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('en'),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: MyWorkCardMetadataRow(
                    beacon: beacon,
                    viewModel: viewModel,
                    currentUserId: 'viewer',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(BeaconHudRowIcons.you), findsOneWidget);
      expect(
        find.text('Waiting for author to review your offer'),
        findsOneWidget,
      );
    },
  );
}
