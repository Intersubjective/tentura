import 'dart:async';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_state.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_step_sheet.dart';
import 'package:tentura/features/beacon_threads/data/service/beacon_room_composer_draft_store.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'request_phone_fixtures.dart';
import 'request_reading_finders.dart';
import 'request_tabs_scroll_scenario.dart';

const _title = 'Help move the library shelves';
const _draft = 'I can bring the trolley';

class _CountingThreads extends Cubit<ThreadsState> implements ThreadsCubit {
  _CountingThreads() : super(beaconViewHarnessThreadsState());

  int fetches = 0;

  @override
  Future<void> fetch({bool silent = false}) async => fetches++;
}

class _ReadReceipts extends FakeBeaconThreadsRepository {
  _ReadReceipts() : super(userId: kBeaconViewHarnessAuthorId);

  final marks = <DateTime>[];
  final _arrivals = StreamController<BeaconRoomInvalidation>.broadcast();

  @override
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _arrivals.stream;

  /// Another participant posts [message]; the realtime hint reaches the app.
  void arrive(RoomMessage message) {
    messages = [...messages, message];
    _arrivals.add(
      BeaconRoomInvalidation(
        beaconId: kBeaconViewHarnessBeaconId,
        entityType: BeaconRoomEntityType.roomMessage,
        operation: RealtimeOperation.insert,
        messageId: message.id,
      ),
    );
  }

  @override
  Future<DateTime> markThreadSeen({
    required String beaconId,
    required String threadId,
    required DateTime readThroughAt,
  }) async {
    marks.add(readThroughAt);
    return readThroughAt;
  }
}

Future<BeaconViewHarness> _open(
  WidgetTester tester, {
  String locale = 'en',
  _ReadReceipts? repo,
  bool planLink = false,
  bool peopleOffers = false,
  ThreadsCubit? threads,
  Size size = kPhoneSurface,
}) async {
  if (size == kPhoneSurface) await usePhoneSurface(tester);
  final room = await seedRequestRoom(
    tester,
    messageCount: 40,
    repository: repo,
  );
  final hierarchy = HierarchyWithActiveChildren();
  addTearDown(hierarchy.close);
  final base = beaconViewHarnessAuthorState();
  final state = base.copyWith(
    beacon: base.beacon.copyWith(
      title: locale == 'ru' ? kRequestLongRuTitle : _title,
    ),
    helpOffers: [
      if (peopleOffers)
        for (final declined in [false, true])
          TimelineHelpOffer(
            user: Profile(
              id: 'helper-$declined',
              displayName: declined ? 'Rejected' : 'Volunteer',
            ),
            message: 'I can help',
            createdAt: kBeaconViewHarnessNow,
            updatedAt: kBeaconViewHarnessNow,
            coordinationResponse: declined
                ? CoordinationResponseType.notSuitable
                : null,
          ),
    ],
  );
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: Locale(locale),
    beaconState: state,
    threadsState: beaconViewHarnessThreadsState(),
    threadsCubit: threads,
    hierarchyCubit: hierarchy,
    host: room.host,
    roomRepo: room.repo,
    plan: planLink ? kBeaconViewHarnessOneStepPlan : null,
    viewTab: planLink ? 'plan' : 'now',
    stepId: planLink ? 'PS-harness-1' : null,
  );
  await settleReading(tester);
  return harness;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await settleReading(tester);
}

Future<double> _scrollOverview(WidgetTester tester) async {
  await tester.drag(overview, const Offset(0, -420));
  await settleReading(tester);
  final y = readingPosition(tester, overview).pixels;
  expect(y, greaterThan(250));
  return y;
}

void _expectNow(WidgetTester tester, BeaconViewHarness harness) {
  expectOverviewStart(tester);
  expect(
    tester
        .getRect(find.byType(BeaconOperationalHeaderCard))
        .overlaps(tester.getRect(overview)),
    isTrue,
  );
  expect(
    Uri.parse(harness.router.replacedPaths.last).queryParameters['tab'],
    'now',
  );
}

void requestReadingPositionScenario() {
  setUp(resetBeaconRoomComposerDraftStoreForTest);
  tearDown(resetBeaconRoomComposerDraftStoreForTest);
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final locale in ['en', 'ru']) {
    testWidgets(
      'phone title is an actionable button named for the Request in $locale',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await _open(tester, locale: locale);
          await _tap(tester, discussionTab);
          expect(composer, findsOneWidget);
          final name = locale == 'ru' ? kRequestLongRuTitle : _title;
          final node = tester.getSemantics(toolbarTitle(name));
          expect(node.label, contains(name));
          expect(node.flagsCollection.isButton, isTrue);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  for (final (label, key) in [
    ('tap', null),
    ('Enter', LogicalKeyboardKey.enter),
    ('Space', LogicalKeyboardKey.space),
  ]) {
    testWidgets(
      'title $label from older messages opens Overview at the start without losing the draft',
      (tester) async {
        final repo = _ReadReceipts();
        final harness = await _open(tester, repo: repo);
        await _scrollOverview(tester);
        await _tap(tester, discussionTab);
        await tester.enterText(composer, _draft);
        await settleReading(tester);
        final anchor = await readOlderMessages(tester);
        final title = toolbarTitle(_title);
        if (key == null) {
          await _tap(tester, title);
        } else {
          await activateTitleWithKey(tester, title, key);
        }
        _expectNow(tester, harness);
        await _tap(tester, discussionTab);
        expect(draftText(tester), _draft);
        expectReadingAnchor(tester, anchor);
        expect(repo.createMessageCalls, 0);
      },
    );
  }

  for (final reset in [false, true]) {
    testWidgets(
      reset
          ? 'reselecting Overview resets only Overview, not the Discussion anchor'
          : 'ordinary tab changes restore both the Overview offset and visible Discussion row',
      (tester) async {
        final harness = await _open(tester);
        final overviewY = await _scrollOverview(tester);
        await _tap(tester, discussionTab);
        final anchor = await readOlderMessages(tester);
        final chatY = readingPosition(tester, discussion).pixels;
        await _tap(tester, overviewTab);
        expect(
          readingPosition(tester, overview).pixels,
          closeTo(overviewY, .5),
        );
        if (reset) {
          await _tap(tester, overviewTab);
          _expectNow(tester, harness);
        }
        await _tap(tester, discussionTab);
        expectReadingAnchor(tester, anchor);
        expect(readingPosition(tester, discussion).pixels, closeTo(chatY, 1));
      },
    );
  }

  testWidgets(
    'returning by title while Discussion loads leaves the hidden room unread',
    (tester) async {
      final repo = _ReadReceipts();
      final harness = await _open(tester, repo: repo);
      expect(
        repo.fetchMessagesCallCount,
        0,
        reason: 'Overview must not activate the offstage Discussion room',
      );
      final pending = Completer<void>();
      repo.fetchMessagesCompleter = pending;
      await _tap(tester, discussionTab);
      expect(repo.fetchMessagesCallCount, greaterThan(0));
      await _tap(tester, toolbarTitle(_title));
      pending.complete();
      await settleReading(tester);
      _expectNow(tester, harness);
      expect(repo.marks, isEmpty);
      await _tap(tester, discussionTab);
      expect(messageVisible(tester, repo.messages.last.id), isTrue);
      expect(repo.marks, contains(repo.messages.last.createdAt));
    },
  );

  testWidgets(
    'a message arriving while Overview is shown stays unread until Discussion presents it',
    (tester) async {
      final repo = _ReadReceipts();
      await _open(tester, repo: repo);
      await _tap(tester, discussionTab);
      await tester.enterText(composer, _draft);
      await settleReading(tester);
      final anchor = await readOlderMessages(tester);
      await _tap(tester, toolbarTitle(_title));
      expectOverviewStart(tester);
      const helper = Profile(id: 'helper-remote', displayName: 'Volunteer');
      final arrival = RoomMessage(
        id: 'm-remote-arrival',
        beaconId: kBeaconViewHarnessBeaconId,
        authorId: helper.id,
        body: 'The trolley is here',
        createdAt: repo.messages.last.createdAt.add(const Duration(minutes: 1)),
        author: helper,
      );
      repo.arrive(arrival);
      await settleReading(tester);
      bool readThroughArrival() =>
          repo.marks.any((at) => !at.isBefore(arrival.createdAt));
      expect(overview, findsOneWidget);
      expect(messageTile(arrival.id), findsNothing);
      expect(readThroughArrival(), isFalse, reason: 'Hidden chat stays unread');

      await _tap(tester, discussionTab);
      expect(draftText(tester), _draft);
      expectReadingAnchor(tester, anchor);
      expect(messageVisible(tester, arrival.id), isFalse);
      expect(readThroughArrival(), isFalse, reason: 'Not presented yet');

      await tester.drag(discussion, const Offset(0, -4000));
      await settleReading(tester);
      expect(messageVisible(tester, arrival.id), isTrue);
      expect(repo.marks, contains(arrival.createdAt));
      expect(repo.createMessageCalls, 0);
    },
  );

  testWidgets(
    'Discussion reselect still folds the room back to its start and '
    'refreshes it; the title does neither',
    (tester) async {
      final threads = _CountingThreads();
      addTearDown(threads.close);
      final repo = _ReadReceipts();
      final harness = await _open(tester, threads: threads, repo: repo);
      await _tap(tester, discussionTab);
      final newest = repo.messages.last.id;
      expect(messageVisible(tester, newest), isTrue);
      final anchor = await readOlderMessages(tester);
      expect(messageVisible(tester, newest), isFalse);
      final before = threads.fetches;

      await _tap(tester, discussionTab);
      // Requests have a single General room, so the fold is the room
      // remounted at its initial position: the older-history anchor is
      // dropped and the newest message is in view again.
      expect(threads.fetches, before + 1);
      expect(messageVisible(tester, newest), isTrue);
      expect(
        readingPosition(tester, discussion).extentAfter,
        lessThan(1),
        reason: 'Reselect must not keep the older-history reading position',
      );
      expect(anchor.id, isNot(newest));

      final folded = await readOlderMessages(tester);
      await _tap(tester, toolbarTitle(_title));
      _expectNow(tester, harness);
      expect(threads.fetches, before + 1);
      await _tap(tester, discussionTab);
      expectReadingAnchor(tester, folded);
    },
  );

  testWidgets('title navigation preserves the unsent Discussion leave guard', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, discussionTab);
    await tester.enterText(composer, _draft);
    await _tap(tester, toolbarTitle(_title));
    expectOverviewStart(tester);
    await tester.binding.handlePopRoute();
    await settleReading(tester);
    expect(find.text('Leave without saving?'), findsOneWidget);
  });

  testWidgets(
    'a targeted Plan step opens once and the title leaves Plan for Overview',
    (tester) async {
      final harness = await _open(tester, planLink: true);
      final sheet = find.byType(PlanStepSheet);
      expect(inside(sheet, find.text('Harness step')), findsOneWidget);
      Navigator.of(tester.element(sheet)).pop();
      await settleReading(tester);
      await _tap(tester, toolbarTitle(_title));
      _expectNow(tester, harness);
      await _tap(tester, find.byKey(TestIds.key(TestIds.beaconTabPlan)));
      expect(sheet, findsNothing);
      expect(find.text('Harness step'), findsWidgets);
    },
  );

  testWidgets(
    'People reselect folds declined offers and the title returns to Overview',
    (tester) async {
      final harness = await _open(tester, peopleOffers: true);
      final people = find.byKey(TestIds.key(TestIds.beaconTabPeople));
      await _tap(tester, people);
      final declined = find.text('Declined offers (1)');
      final list = find
          .ancestor(of: declined, matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(declined, 150, scrollable: list);
      // Clear the bottom edge so the fold header itself takes the tap.
      await tester.drag(list, const Offset(0, -150));
      await settleReading(tester);
      await _tap(tester, declined);
      expect(find.text('Rejected'), findsOneWidget);
      await _tap(tester, people);
      expect(find.text('Rejected'), findsNothing);
      expect(find.text('Offers to review'), findsWidgets);
      await _tap(tester, toolbarTitle(_title));
      _expectNow(tester, harness);
    },
  );
}

void desktopRequestTitleScenario() {
  testWidgets(
    'clicking the split detail title selects Overview at the start',
    (tester) async {
      addTearDown(unregisterBeaconViewHarnessGetIt);
      final harness = await _open(tester, size: kBeaconViewHarnessExpanded);
      await _tap(tester, find.byKey(TestIds.key(TestIds.beaconTabPeople)));
      expect(overview, findsNothing);
      expect(composer, findsOneWidget);
      await tester.tap(
        inside(requestDetailHeader, find.text(_title)),
        kind: PointerDeviceKind.mouse,
      );
      await settleReading(tester);
      expect(overview, findsOneWidget);
      expect(readingPosition(tester, overview).pixels, closeTo(0, .5));
      expect(
        Uri.parse(harness.router.replacedPaths.last).queryParameters['tab'],
        'now',
      );
    },
  );
}

/// The same tile, not merely the scroll offset, must return after a tab switch.
Future<void> expectMiddleMessageRestored(WidgetTester tester) async {
  final position = readingPosition(tester, discussion);
  expect(position.maxScrollExtent, greaterThan(0));
  await tester.drag(discussion, Offset(0, position.maxScrollExtent / 2));
  await settleReading(tester);
  expect(position.extentBefore, greaterThan(0));
  expect(position.extentAfter, greaterThan(0));
  final anchor = visibleAnchor(tester);
  await _tap(tester, overviewTab);
  expect(overview, findsOneWidget);
  await _tap(tester, discussionTab);
  expectReadingAnchor(tester, anchor);
  final restored =
      tester.getTopLeft(messageTile(anchor.id)).dy -
      tester
          .getTopLeft(
            find
                .descendant(of: discussion, matching: find.byType(Scrollable))
                .first,
          )
          .dy;
  debugPrint(
    'Request restored message=${anchor.id} before=${anchor.dy} after=$restored',
  );
}
