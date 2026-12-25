// In the scrolling chat list a long message keeps its opened or folded state,
// and folding it back leaves it on screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/typography_expectations.dart';
import 'support/folded_message_finders.dart';

const _more = 'Показать полностью';
const _less = 'Свернуть';

class _ProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'me', displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _PresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

RoomMessage _message(String id, int minute, String body) => RoomMessage(
  id: id,
  beaconId: 'b1',
  authorId: 'other',
  author: const Profile(id: 'other', displayName: 'Alex'),
  body: body,
  createdAt: DateTime.utc(2026, 6, 30, 10).add(Duration(minutes: minute)),
);

List<RoomMessage> _fillers(int from, int count) => [
  for (var i = from; i < from + count; i++)
    _message('f$i', i, 'Short message $i\nsecond line\nthird line'),
];

Finder _tile(String id) => find.byWidgetPredicate(
  (w) => w is RoomMessageTile && w.message.id == id,
);

Finder _inTile(String id, String label) =>
    find.descendant(of: _tile(id), matching: foldControl(label));

Future<void> _pump(
  WidgetTester tester,
  List<RoomMessage> messages, {
  required Size size,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _ProfileCubit()),
        BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
      ],
      child: MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: BasicChatBody(
                messages: messages,
                myProfile: const Profile(id: 'me', displayName: 'Me'),
                participants: const [],
                isLoading: false,
                imageRepository: ImageRepository(),
                clipboardImageRepository: ClipboardImageRepository(),
                enableComposerAttachments: false,
                enableParticipantMentions: false,
                onSend: (_, _) async => true,
                onToggleReaction: (_, _) async {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Walks the list until [finder] is built, then brings it on screen.
Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  double alignment = 0.5,
}) async {
  final position = _position(tester);
  if (finder.evaluate().isEmpty) {
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    while (finder.evaluate().isEmpty &&
        position.pixels < position.maxScrollExtent) {
      position.jumpTo(
        (position.pixels + 200).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
    }
  }
  expect(finder, findsOneWidget);
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: alignment,
  );
  await tester.pumpAndSettle();
}

void main() {
  // Real glyph widths: the test font is far wider than the app's.
  setUpAll(loadBundledBodyFont);

  for (final size in [const Size(375, 667), const Size(1440, 900)]) {
    testWidgets('an opened message stays open after scrolling away and back at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      // Ids are per size: what one run opened is not open in the next.
      final longId = 'long-${size.width.toInt()}';
      final twinId = 'twin-${size.width.toInt()}';
      final long = _message(longId, 100, numberedLines(30));
      final twin = _message(twinId, 101, numberedLines(30));
      final messages = [..._fillers(0, 4), long, twin, ..._fillers(102, 30)];
      await _pump(tester, messages, size: size);

      await _scrollTo(tester, _inTile(longId, _more));
      await tapAndSettle(tester, _inTile(longId, _more));

      final position = _position(tester);
      for (var i = 0; i < 6; i++) {
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      expect(_tile(longId), findsNothing, reason: 'the row left the list');

      await _scrollTo(tester, _inTile(longId, _less), alignment: 1);
      expect(
        visibleNumberedLines(tester, _tile(longId), 30),
        firstLines(30),
      );
      expect(_inTile(longId, _more), findsNothing);
      // Scrolled to the end of the message: the last line and the control are
      // on screen, not only built.
      final list = tester.getRect(find.byType(ListView)).inflate(0.5);
      for (final rect in [
        visibleTextRect(tester, _tile(longId), numberedLine(30))!,
        tester.getRect(_inTile(longId, _less)),
      ]) {
        expect(list.contains(rect.topLeft), isTrue, reason: '$rect in $list');
        expect(
          list.contains(rect.bottomRight),
          isTrue,
          reason: '$rect in $list',
        );
      }

      // Only the message the reader opened is open.
      await _scrollTo(tester, _inTile(twinId, _more));
      expect(
        visibleTextRect(tester, _tile(twinId), numberedLine(30)),
        isNull,
      );

      // Older history arriving above moves every row; the state stays with
      // its message.
      await _pump(
        tester,
        [..._fillers(-5, 5), ...messages],
        size: size,
      );
      await _scrollTo(tester, _inTile(longId, _less), alignment: 1);
      await _scrollTo(tester, _inTile(twinId, _more));
      expect(_inTile(twinId, _less), findsNothing);
    });
  }

  testWidgets('folding back a message whose start is above the screen keeps it '
      'on screen', (tester) async {
    await _pump(
      tester,
      [
        ..._fillers(0, 10),
        _message('long', 100, numberedLines(60)),
        ..._fillers(101, 30),
      ],
      size: const Size(375, 667),
    );
    await _scrollTo(tester, _inTile('long', _more));
    await tapAndSettle(tester, _inTile('long', _more));

    await _scrollTo(tester, _inTile('long', _less), alignment: 0.8);
    final list = tester.getRect(find.byType(ListView));
    expect(
      tester.getRect(_tile('long')).top,
      lessThan(list.top - 200),
      reason: 'the start of the message is well above the screen',
    );

    await tapAndSettle(tester, _inTile('long', _less));

    expect(tester.takeException(), isNull);
    final visible = list.inflate(0.5);
    for (final finder in [
      find.descendant(
        of: _tile('long'),
        matching: find.byWidgetPredicate(
          (w) => w is Material && w.shape is RoomMessageBubbleShape,
        ),
      ),
      _inTile('long', _more),
    ]) {
      expect(finder, findsOneWidget);
      final rect = tester.getRect(finder);
      expect(visible.contains(rect.topLeft), isTrue, reason: '$rect in $list');
      expect(
        visible.contains(rect.bottomRight),
        isTrue,
        reason: '$rect in $list',
      );
    }
  });
}
