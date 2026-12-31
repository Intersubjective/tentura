// Range poll rating inside the chat: gestures next to the scrolling list and
// the composer, and the viewer's own scores from the server response to the
// card (real GraphQL mapping, repository and RoomCubit).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/a11y_spoken.dart';
import '../../support/range_poll_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'room_cubit_fakes.dart';
import 'support/poll_rating_bar.dart';
import 'support/poll_result_row.dart';
import 'support/room_body_harness.dart';
import 'support/room_hint_wire_harness.dart';

const _a = 'Суббота';
const _b = 'Воскресенье';
const _submit = 'Отправить оценки';
const _change = 'Изменить ответ';

String _pollJson({
  int? mineA,
  int? mineB,
  bool others = true,
}) => jsonEncode({
  'id': 'poll-1',
  'question': 'Когда встречаемся?',
  'pollType': 'range',
  'isAnonymous': true,
  'allowRevote': true,
  'myVariantIds': [if (mineA != null) 'a', if (mineB != null) 'b'],
  'totalVotes': mineA == null && mineB == null ? 0 : (others ? 2 : 1),
  'variants': [
    {
      'id': 'a',
      'description': _a,
      'votesCount': mineA == null ? 0 : (others ? 2 : 1),
      'avgScore': mineA == null ? null : (others ? 3.0 : mineA.toDouble()),
      ...ownScoreFields(mineA),
    },
    {
      'id': 'b',
      'description': _b,
      'votesCount': mineB == null ? 0 : (others ? 2 : 1),
      'avgScore': mineB == null ? null : (others ? 3.0 : mineB.toDouble()),
      ...ownScoreFields(mineB),
    },
  ],
});

Map<String, dynamic> _pollRow(String pollJson) => roomHintWireMessageRow(
  id: 'm-poll',
  authorId: 'u-author',
  authorTitle: 'Автор',
  createdAt: DateTime.utc(2026, 6, 30).toIso8601String(),
  linkedPollingId: 'poll-1',
  pollDataJson: pollJson,
);

class _RecordingPolling extends Fake implements PollingRepository {
  final votes = <String>[];

  @override
  Future<void> vote({
    required String pollingId,
    required List<String> variantIds,
    int? score,
  }) async {
    votes.add('${variantIds.single}:$score');
  }
}

/// Lets a test hold back the refresh that follows a vote.
class _HeldRepository extends RoomOverRealHintWireRepository {
  // The harness constructor uses a private parameter in another library.
  // ignore: use_super_parameters
  _HeldRepository(BeaconThreadsRepository real) : super(real);

  Completer<void>? gate;

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) async {
    await gate?.future;
    return super.fetchMessages(
      beaconId: beaconId,
      beforeIso: beforeIso,
      threadItemId: threadItemId,
    );
  }
}

typedef _Room = ({
  RoomHintWireServer server,
  RoomHintWire wire,
  _HeldRepository repo,
  _RecordingPolling polling,
  RoomCubit cubit,
});

Future<_Room> _openRoom(WidgetTester tester, String pollJson) async {
  await usePhoneSurface(tester);
  await GetIt.I.reset();
  addTearDown(GetIt.I.reset);
  registerRoomCubitProfileCubit(roomHintWireViewerId);
  GetIt.I
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(ClipboardImageRepository());

  final server = RoomHintWireServer()..messageRows = [_pollRow(pollJson)];
  final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
  addTearDown(() => tester.runAsync(wire.close));
  final repo = _HeldRepository(wire.repository)
    ..participants = [
      BeaconParticipant(
        id: 'p-viewer',
        beaconId: kRoomCubitFakeBeaconId,
        userId: roomHintWireViewerId,
        userTitle: 'Я',
        role: BeaconParticipantRoleBits.helper,
        status: 0,
        roomAccess: RoomAccessBits.admitted,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ];
  final polling = _RecordingPolling();
  late RoomCubit cubit;
  await tester.runAsync(() async {
    cubit = roomCubitForTest(
      repo,
      effects: FakeUiEffectPort(),
      beaconRoomCase: BeaconThreadsCase(
        repo,
        FakeBeaconFactCardRepository(),
        polling,
        FakeBeaconRoomHintsRepository(),
        RoomReadWatermarkStore.testing(),
        RealtimeSyncCase(wire.realtime),
      ),
    );
    await awaitRoomCubitLoad(cubit);
    cubit.syncBeaconStatus(BeaconStatus.open);
  });
  addTearDown(() => tester.runAsync(cubit.close));
  addTearDown(() {
    final gate = repo.gate;
    if (gate != null && !gate.isCompleted) gate.complete();
  });

  await tester.pumpWidget(
    RepaintBoundary(
      key: ratingShotKey,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<RoomCubit>.value(value: cubit),
          BlocProvider<ProfileCubit>.value(
            value: RoomBodyHarnessProfileCubit(
              const Profile(id: roomHintWireViewerId, displayName: 'Я'),
            ),
          ),
          BlocProvider<PresenceCubit>.value(
            value: RoomBodyHarnessPresenceCubit(),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const TenturaResponsiveScope(
            child: Scaffold(body: BeaconRoomBody(enableComposer: false)),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (
    server: server,
    wire: wire,
    repo: repo,
    polling: polling,
    cubit: cubit,
  );
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  // The bubble's double-tap window holds the tap; nothing animates meanwhile,
  // so pumpAndSettle alone would stop before it ends.
  await tester.pump(kDoubleTapTimeout);
  await tester.pumpAndSettle();
}

/// A chat tall enough to scroll, with the poll as its newest message.
Future<void> _pumpLongChat(WidgetTester tester) async {
  const viewer = Profile(id: 'me', displayName: 'Я');
  const other = Profile(id: 'u-other', displayName: 'Другой');
  await pumpBeaconRoomBody(
    tester,
    viewer: viewer,
    width: 375,
    height: 667,
    locale: const Locale('ru'),
    roomState: roomBodyState(
      messages: [
        for (var i = 0; i < 20; i++)
          RoomMessage(
            id: 'm$i',
            beaconId: 'b1',
            authorId: other.id,
            author: other,
            body: 'Сообщение $i',
            createdAt: DateTime.utc(2026, 1, 1, 10, i),
          ),
        RoomMessage(
          id: 'm-poll',
          beaconId: 'b1',
          authorId: other.id,
          author: other,
          body: '',
          createdAt: DateTime.utc(2026, 1, 1, 11),
          linkedPollingId: 'poll-1',
          pollDataJson: _pollJson(),
        ),
      ],
    ),
  );
  await pumpUntilViewportDone(tester);
  await tester.pumpAndSettle();
  // The initial position uses a lazy-list extent estimate. Bring the scale
  // into the visible viewport before starting either pointer gesture.
  await tester.scrollUntilVisible(
    ratingBar('a'),
    120,
    scrollable: find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.pumpAndSettle();
}

void _semanticsTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) => testWidgets(description, (tester) async {
  final semantics = tester.ensureSemantics();
  try {
    await body(tester);
  } finally {
    semantics.dispose();
  }
});

void _expectResultOwnScore(
  String variant, {
  required int count,
  required String average,
  required int? own,
}) {
  final countLabel = L10nRu().beaconRoomPollVotesCount(count);
  final countPattern = RegExp('${RegExp.escape(countLabel)}|\\($count\\)');
  final results = spokenNodes().where(
    (text) => text.contains(variant) && countPattern.hasMatch(text),
  );
  expect(results, hasLength(1), reason: 'One spoken result for $variant');
  final result = results.single;
  expect(result, contains(average));
  final remainder = result
      .replaceFirst(variant, '')
      .replaceFirst(countPattern, '')
      .replaceFirst(RegExp('${RegExp.escape(average)}(?:/5)?'), '');
  final scores = RegExp(r'\b[1-5]\b').allMatches(remainder).map((m) => m[0]);
  if (own == null) {
    expect(
      scores,
      isEmpty,
      reason: '$variant should not announce an own score',
    );
  } else {
    expect(scores, contains('$own'), reason: '$variant own score');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _semanticsTest(
    'a first-vote range poll loaded in chat labels both ends of each option',
    (
      tester,
    ) async {
      final room = await _openRoom(tester, _pollJson());
      expect(room.server.queried, contains('RoomMessageList'));
      for (final option in [_a, _b]) {
        expect(ratingSegment(option, 1), findsOneWidget);
        expect(ratingSegment(option, 5), findsOneWidget);
      }
      expectRatingCaptions(
        tester,
        options: const [('a', _a), ('b', _b)],
        against: 'против',
        stronglyFor: 'очень за',
      );
    },
  );

  group('The rating bar inside the chat', () {
    _semanticsTest(
      'a vertical drag from a segment scrolls the chat and keeps the score',
      (tester) async {
        await _pumpLongChat(tester);
        double offset() => listScrollableState(tester).position.pixels;

        var before = offset();
        await tester.drag(ratingSegment(_a, 2), const Offset(0, 150));
        await tester.pumpAndSettle();
        expect(offset(), isNot(before));
        expect(selectedRatings(tester, _a), isEmpty);

        expect(ratingSegment(_a, 4), findsOneWidget);
        await tester.ensureVisible(ratingSegment(_a, 4));
        await tester.pumpAndSettle();
        await tester.tap(ratingSegment(_a, 4));
        await tester.pumpAndSettle();
        before = offset();
        await tester.drag(ratingSegment(_a, 2), const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(offset(), isNot(before));
        expect(selectedRatings(tester, _a), [4]);
      },
    );

    _semanticsTest('tap and drag on the bar leave the composer focused', (
      tester,
    ) async {
      await _pumpLongChat(tester);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      final composer = FocusManager.instance.primaryFocus;
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasPrimaryFocus,
        isTrue,
      );

      expect(ratingSegment(_a, 4), findsOneWidget);
      await tester.ensureVisible(ratingSegment(_a, 4));
      await tester.pumpAndSettle();
      await tester.tap(ratingSegment(_a, 4));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(composer));

      final from = tester.getCenter(ratingSegment(_a, 2));
      await tester.dragFrom(
        from,
        tester.getCenter(ratingSegment(_a, 5)) - from,
      );
      await tester.pumpAndSettle();
      expect(selectedRatings(tester, _a), [5]);
      expect(FocusManager.instance.primaryFocus, same(composer));
      expect(find.byType(Slider), findsNothing);
    });
  });

  group("The viewer's own scores from the server", () {
    _semanticsTest('prefill Change answer after a fresh load of the chat', (
      tester,
    ) async {
      await _openRoom(tester, _pollJson(mineA: 4, mineB: 2));
      await _tap(tester, find.text(_change));

      expect(selectedRatings(tester, _a), [4]);
      expect(selectedRatings(tester, _b), [2]);
    });

    _semanticsTest('are marked in the results and follow the server', (
      tester,
    ) async {
      final room = await _openRoom(tester, _pollJson(mineA: 5));
      expect(checksInRow(tester, [_a, _b], _a), 1);
      expect(checksInRow(tester, [_a, _b], _b), 0);
      _expectResultOwnScore(_a, count: 2, average: '3.0', own: 5);

      final update = _pollJson(mineB: 2);
      room.server.messageRows = [_pollRow(update)];
      await tester.runAsync(() async {
        final received = room.cubit.stream.firstWhere(
          (state) => state.messages.any(
            (message) =>
                message.id == 'm-poll' && message.pollDataJson == update,
          ),
        );
        room.wire.pushPollVote();
        await received.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();

      expect(checksInRow(tester, [_a, _b], _a), 0);
      expect(checksInRow(tester, [_a, _b], _b), 1);
      _expectResultOwnScore(_b, count: 2, average: '3.0', own: 2);
    });

    testWidgets('own vote fill follows the option from the room response', (
      tester,
    ) async {
      await _openRoom(tester, _pollJson(mineB: 2));

      final own = resultBackground(tester, find.text(_b));
      final other = resultBackground(tester, find.text(_a));
      final color = Theme.of(tester.element(own)).colorScheme.primaryContainer;
      expect(resultDecoration(tester, other).color, isNull);
      final decoration = resultDecoration(tester, own);
      expect(decoration.color, color.withValues(alpha: 0.4));
      expect(decoration.borderRadius, BorderRadius.circular(16));
    });

    testWidgets('an average from the server stands left of its option', (
      tester,
    ) async {
      final json = jsonDecode(_pollJson(mineA: 4)) as Map<String, dynamic>;
      ((json['variants'] as List).first as Map<String, dynamic>)['avgScore'] =
          4.2;
      await _openRoom(tester, jsonEncode(json));

      final average = find.text('4.2');
      expect(average, findsOneWidget);
      expect(
        tester.getRect(average).right,
        lessThanOrEqualTo(tester.getRect(find.text(_a)).left),
      );
      expect(find.text('—'), findsOneWidget);
      expect(find.textContaining('/5'), findsNothing);
    });
  });

  group('Right after Submit, before the server refresh', () {
    _semanticsTest('two ratings count as one vote and both are own', (
      tester,
    ) async {
      final room = await _openRoom(tester, _pollJson());
      await _tap(tester, ratingSegment(_a, 4));
      await _tap(tester, ratingSegment(_b, 2));
      room.repo.gate = Completer<void>();
      await _tap(tester, find.text(_submit));

      expect(room.polling.votes, unorderedEquals(['a:4', 'b:2']));
      expect(find.text('1 голос'), findsOneWidget);
      expect(find.text('2 голоса'), findsNothing);
      _expectResultOwnScore(_a, count: 1, average: '4.0', own: 4);
      _expectResultOwnScore(_b, count: 1, average: '2.0', own: 2);
      await _tap(tester, find.text(_change));
      expect(selectedRatings(tester, _a), [4]);
      expect(selectedRatings(tester, _b), [2]);
    });

    _semanticsTest('a removed rating leaves no count and no average', (
      tester,
    ) async {
      final room = await _openRoom(
        tester,
        _pollJson(mineA: 4, mineB: 2, others: false),
      );
      await _tap(tester, find.text(_change));
      await _tap(tester, ratingSegment(_b, 2));
      room.repo.gate = Completer<void>();
      await _tap(tester, find.text(_submit));

      expect(room.polling.votes, ['b:0']);
      expect(find.text('(0)'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.textContaining('0.0'), findsNothing);
      expect(find.text('1 голос'), findsOneWidget);
      _expectResultOwnScore(_a, count: 1, average: '4.0', own: 4);
      _expectResultOwnScore(_b, count: 0, average: '—', own: null);
    });

    _semanticsTest('removing every rating returns the unvoted bars', (
      tester,
    ) async {
      final room = await _openRoom(
        tester,
        _pollJson(mineA: 4, mineB: 2, others: false),
      );
      await _tap(tester, find.text(_change));
      await _tap(tester, ratingSegment(_a, 4));
      await _tap(tester, ratingSegment(_b, 2));
      room.repo.gate = Completer<void>();
      await _tap(tester, find.text(_submit));

      expect(room.polling.votes, unorderedEquals(['a:0', 'b:0']));
      expect(find.text(_submit), findsOneWidget);
      expect(find.text(_change), findsNothing);
      expect(find.text('Нет голосов'), findsOneWidget);
      expect(selectedRatings(tester, _a), isEmpty);
      expect(selectedRatings(tester, _b), isEmpty);
    });
  });
}
