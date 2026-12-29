// A long chat message is folded in place: a text of more than 12 laid-out lines
// shows its first 8 and «Show in full»; expanded it shows «Collapse».

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_message_mention_span.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/beacon_threads/domain/room_message_receipt.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_receipt_glyph.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/typography_expectations.dart';
import 'support/folded_message_finders.dart';

const _viewer = Profile(id: 'viewer', displayName: 'Me');
const _other = Profile(id: 'u1', displayName: 'Author');

const _phone = Size(375, 667);
const _desktop = Size(1440, 900);
const _sizes = [_phone, _desktop];

const _more = 'Показать полностью';
const _less = 'Свернуть';

class _FakePlatformRepository implements PlatformRepositoryPort {
  final opened = <Uri>[];

  @override
  Future<String> getAppVersion() async => 'test';

  @override
  Future<String> getStringFromClipboard() async => '';

  @override
  Future<void> launchUri(Uri uri) async {}

  @override
  Future<void> launchUserLink(Uri uri) async => opened.add(uri);
}

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _viewer);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _MockPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

class _RouteCounter extends NavigatorObserver {
  int pushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushes++;
}

// Every message is a new one, so nothing opened in one test (or before a
// re-pump) is already open in the next.
var _messages = 0;

RoomMessage _message(
  String body, {
  Profile author = _other,
  Map<String, int> reactionCounts = const {},
  List<RoomMessageAttachment> attachments = const [],
  List<RoomMessageMentionSpan> mentionSpans = const [],
}) => RoomMessage(
  id: 'm${++_messages}',
  beaconId: 'b1',
  authorId: author.id,
  author: author,
  body: body,
  createdAt: DateTime.utc(2026, 10, 21, 9, 30),
  reactionCounts: reactionCounts,
  attachments: attachments,
  mentionSpans: mentionSpans,
);

final _tile = find.byType(RoomMessageTile);

final _bubble = find.byWidgetPredicate(
  (w) => w is Material && w.shape is RoomMessageBubbleShape,
);

void main() {
  // Real glyph widths: the test font is far wider than the app's.
  setUpAll(loadBundledBodyFont);

  late _FakePlatformRepository platform;
  late List<RoomMessage> actions;
  late _RouteCounter routes;

  setUp(() async {
    await GetIt.I.reset();
    platform = _FakePlatformRepository();
    GetIt.I.registerSingleton<PlatformRepositoryPort>(platform);
    actions = [];
    routes = _RouteCounter();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  Future<void> pump(
    WidgetTester tester,
    RoomMessage message, {
    Size size = _phone,
    Locale locale = const Locale('ru'),
    RoomMessageReceipt? receipt,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
          BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
        ],
        child: MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: locale,
          navigatorObservers: [routes],
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: SingleChildScrollView(
                  child: RoomMessageTile(
                    message: message,
                    myProfile: _viewer,
                    receipt: receipt,
                    onToggleReaction: (_, _) async {},
                    onActionsPressed: actions.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    routes.pushes = 0;
  }

  Future<void> tapControl(WidgetTester tester, String label) async {
    expect(foldControl(label), findsOneWidget);
    await tester.ensureVisible(foldControl(label));
    await tester.pumpAndSettle();
    await tapAndSettle(tester, foldControl(label));
    expect(tester.takeException(), isNull);
  }

  void expectFolded(WidgetTester tester, {int lines = 30}) {
    expect(visibleNumberedLines(tester, _tile, lines), firstLines(8));
    expect(foldControl(_more), findsOneWidget);
    expect(foldControl(_less), findsNothing);
  }

  void expectExpanded(WidgetTester tester, {int lines = 30}) {
    expect(visibleNumberedLines(tester, _tile, lines), firstLines(lines));
    expect(foldControl(_less), findsOneWidget);
    expect(foldControl(_more), findsNothing);
  }

  void expectNoControl() {
    expect(foldControl(_more), findsNothing);
    expect(foldControl(_less), findsNothing);
  }

  for (final size in _sizes) {
    group('at ${size.width.toInt()}x${size.height.toInt()}', () {
      testWidgets('a 30-line message shows 8 lines, expands and collapses', (
        tester,
      ) async {
        await pump(tester, _message(numberedLines(30)), size: size);
        expectFolded(tester);

        await tapControl(tester, _more);
        expectExpanded(tester);

        await tapControl(tester, _less);
        expectFolded(tester);
      });

      testWidgets('messages of 10 and 12 lines are whole with no fold control '
          'and a 13-line one is folded to 8', (tester) async {
        for (final count in [10, 12]) {
          await pump(tester, _message(numberedLines(count)), size: size);
          expect(
            visibleNumberedLines(tester, _tile, count),
            firstLines(count),
          );
          expectNoControl();
          await tester.pumpWidget(const SizedBox());
        }

        await pump(tester, _message(numberedLines(13)), size: size);
        expectFolded(tester, lines: 13);
      });

      testWidgets('13 one-character lines are folded', (tester) async {
        const body = 'a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\nm';
        await pump(tester, _message(body), size: size);

        expect(visibleBodyLineRects(tester, _tile, body), hasLength(8));
        expect(foldControl(_more), findsOneWidget);
      });

      testWidgets('fold controls expand and collapse without opening actions, '
          'but plain text opens them', (tester) async {
        await pump(tester, _message(numberedLines(30)), size: size);

        await tapControl(tester, _more);
        expect(actions, isEmpty);
        expectExpanded(tester);

        await tapControl(tester, _less);
        expect(actions, isEmpty);
        expectFolded(tester);

        // Unlike the controls, the plain text opens message actions.
        await tester.tapAt(
          visibleTextRect(tester, _tile, numberedLine(2))!.center,
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(actions, hasLength(1));
        expect(actions.single.body, numberedLines(30));

        await tester.longPressAt(
          visibleTextRect(tester, _tile, numberedLine(2))!.center,
        );
        await tester.pumpAndSettle();
        expect(actions, hasLength(2));
        expect(actions.last.body, numberedLines(30));
      });

      testWidgets('the message opens and closes inside its own bubble, with no '
          'popup or new page', (tester) async {
        await pump(tester, _message(numberedLines(30)), size: size);

        await tapControl(tester, _more);
        expect(routes.pushes, 0);
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(_bubble, findsOneWidget);
        expect(visibleNumberedLines(tester, _bubble, 30), firstLines(30));

        await tapControl(tester, _less);
        expect(routes.pushes, 0);
        expect(visibleNumberedLines(tester, _bubble, 30), firstLines(8));
        expect(foldControl(_more), findsOneWidget);
      });

      testWidgets('time and read status stay inside the bubble and clear of '
          'the text and the control', (tester) async {
        final body = numberedLines(30);
        await pump(
          tester,
          _message(body, author: _viewer),
          size: size,
          receipt: const RoomMessageReceipt(
            state: RoomMessageReceiptState.read,
            readerIds: ['u1'],
          ),
        );

        void check(String label) {
          final time = find.descendant(
            of: _tile,
            matching: find.textContaining(RegExp(r'^\d{1,2}:\d{2}')),
          );
          final glyph = find.byType(RoomMessageReceiptGlyph);
          expect(time, findsOneWidget);
          expect(glyph, findsOneWidget);
          expect(foldControl(label), findsOneWidget);
          final bubble = tester.getRect(_bubble).inflate(0.5);
          final control = tester.getRect(foldControl(label));
          final lines = visibleBodyLineRects(tester, _tile, body);
          expect(lines, isNotEmpty);
          for (final meta in [tester.getRect(time), tester.getRect(glyph)]) {
            expect(bubble.contains(meta.topLeft), isTrue, reason: '$meta');
            expect(bubble.contains(meta.bottomRight), isTrue, reason: '$meta');
            for (final other in [control, ...lines]) {
              expect(
                meta.deflate(0.5).overlaps(other.deflate(0.5)),
                isFalse,
                reason: '$label: $meta overlaps $other',
              );
            }
          }
        }

        check(_more);
        await tapControl(tester, _more);
        check(_less);
      });
    });
  }

  testWidgets('one paragraph folds on a phone, where it takes more than 12 '
      'lines, and is whole on a wide screen, where it takes no more', (
    tester,
  ) async {
    // Distinct words, so that each can be looked for on screen.
    final words = [for (var i = 100; i < 220; i++) 'w$i'];
    final body = words.join(' ');

    Future<void> expectWholeWithoutControl() async {
      await pump(tester, _message(body), size: _desktop);
      expect(
        visibleBodyLineRects(tester, _tile, body).length,
        inInclusiveRange(2, 12),
      );
      expect(
        words.where((w) => visibleTextRect(tester, _tile, w) == null),
        isEmpty,
        reason: 'every word is on show',
      );
      expectNoControl();
    }

    await expectWholeWithoutControl();

    await tester.pumpWidget(const SizedBox());
    await pump(tester, _message(body));
    expect(visibleBodyLineRects(tester, _tile, body), hasLength(8));
    expect(visibleTextRect(tester, _tile, words.last), isNull);
    expect(foldControl(_more), findsOneWidget);
    await tapControl(tester, _more);
    expect(
      visibleBodyLineRects(tester, _tile, body).length,
      greaterThan(12),
    );
    expect(visibleTextRect(tester, _tile, words.last), isNotNull);

    await tester.pumpWidget(const SizedBox());
    await expectWholeWithoutControl();
  });

  testWidgets('the control is worded in English for an English reader', (
    tester,
  ) async {
    await pump(
      tester,
      _message(numberedLines(30)),
      locale: const Locale('en'),
    );

    await tapControl(tester, 'Show in full');
    expect(foldControl('Show in full'), findsNothing);
    await tapControl(tester, 'Collapse');
    expect(foldControl('Show in full'), findsOneWidget);
  });

  testWidgets('a bubble of very short lines is wide enough for the whole '
      'control label', (tester) async {
    final body = List.generate(30, (i) => i.isEven ? 'a' : 'bc').join('\n');
    await pump(tester, _message(body));

    void check(String label) {
      expect(tester.takeException(), isNull);
      expect(foldControl(label), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(
        foldControl(label),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: label.length),
      );
      expect(boxes.map((b) => b.top.round()).toSet(), hasLength(1));
      expect(
        boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b),
        lessThanOrEqualTo(paragraph.size.width + 0.5),
      );
      final bubble = tester.getRect(_bubble).inflate(0.5);
      final control = tester.getRect(foldControl(label));
      expect(bubble.contains(control.topLeft), isTrue, reason: '$control');
      expect(bubble.contains(control.bottomRight), isTrue, reason: '$control');
    }

    check(_more);
    await tapControl(tester, _more);
    check(_less);
  });

  testWidgets('a long message with a reaction folds and expands with its chip '
      'and time inside the bubble', (tester) async {
    await pump(
      tester,
      _message(numberedLines(30), reactionCounts: const {'❤️': 1}),
    );

    void check() {
      final bubble = tester.getRect(_bubble).inflate(0.5);
      for (final part in [
        find.descendant(of: _tile, matching: find.textContaining('❤️')),
        find.textContaining(RegExp(r'^\d{1,2}:\d{2}')),
      ]) {
        expect(part, findsOneWidget);
        final rect = tester.getRect(part);
        expect(bubble.contains(rect.topLeft), isTrue, reason: '$rect');
        expect(bubble.contains(rect.bottomRight), isTrue, reason: '$rect');
      }
    }

    expectFolded(tester);
    check();
    await tapControl(tester, _more);
    expectExpanded(tester);
    check();
    await tapControl(tester, _less);
    expectFolded(tester);
  });

  testWidgets('a long caption folds but its attachment stays on show', (
    tester,
  ) async {
    await pump(
      tester,
      _message(
        numberedLines(30),
        attachments: const [
          RoomMessageAttachment(
            id: 'notes',
            kind: BeaconRoomMessageAttachmentKind.file,
            position: 0,
            mime: 'text/plain',
            sizeBytes: 2,
            fileName: 'notes.txt',
          ),
        ],
      ),
    );

    expectFolded(tester);
    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('links and mentions in a folded message look and open as in a '
      'short one, and nothing is lost on expanding', (tester) async {
    const head = 'Line 01\nhttps://example.com/top\n@robin see this\nLine 04';
    final body =
        '$head\n${numberedLines(25, from: 5)}\nhttps://example.com/end';
    RoomMessage withMention(String text) => _message(
      text,
      mentionSpans: [
        RoomMessageMentionSpan(
          userId: 'u2',
          offset: text.indexOf('@robin'),
          length: '@robin'.length,
        ),
      ],
    );

    TextStyle? styleOf(String marker) {
      final paragraph = paragraphWith(_tile, marker);
      final offset = plainTextOf(paragraph).indexOf(marker) + 1;
      TextStyle? found;
      var at = 0;
      void walk(InlineSpan span, TextStyle inherited) {
        final style = inherited.merge(span.style);
        if (span is! TextSpan) return;
        final length = span.text?.length ?? 0;
        if (offset >= at && offset < at + length) found ??= style;
        at += length;
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child, style);
        }
      }

      walk(paragraph.text, const TextStyle());
      return found;
    }

    ({Color? color, TextDecoration? decoration, Color? background}) look(
      String marker,
    ) {
      final style = styleOf(marker)!;
      return (
        color: style.color,
        decoration: style.decoration,
        background: style.backgroundColor ?? style.background?.color,
      );
    }

    await pump(tester, withMention(head));
    final link = look('https://example.com/top');
    final mention = look('@robin');
    final plain = look('see this');
    expect(link, isNot(plain));
    expect(mention, isNot(plain));

    await tester.pumpWidget(const SizedBox());
    await pump(tester, withMention(body));
    expect(foldControl(_more), findsOneWidget);
    expect(look('https://example.com/top'), link);
    expect(look('@robin'), mention);

    Future<void> tapText(String marker) async {
      final at = visibleTextRect(tester, _tile, marker);
      expect(at, isNotNull, reason: '$marker is on show');
      await tester.tapAt(at!.center);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    await tapText('https://example.com/top');
    expect(platform.opened, [Uri.parse('https://example.com/top')]);
    expect(actions, isEmpty);

    await tapControl(tester, _more);
    expectWholeBody(
      _tile,
      body,
      first: 'Line 01',
      last: 'https://example.com/end',
    );
    await tester.ensureVisible(foldControl(_less));
    await tester.pumpAndSettle();
    await tapText('https://example.com/end');
    expect(platform.opened.last, Uri.parse('https://example.com/end'));
    expect(actions, isEmpty);
  });
}
