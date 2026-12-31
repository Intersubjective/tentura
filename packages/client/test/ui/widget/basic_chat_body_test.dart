import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/features/beacon_threads/ui/widget/mention_suggestions_overlay.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_unread_divider.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/one_node_button.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/attachment_photo_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/unread_marker_expectations.dart';

class _FakeImageRepository extends Fake implements ImageRepository {
  @override
  Future<List<ImagePicked>> pickMultipleImages() async => [
    ImagePicked(
      bytes: testAttachmentPhoto().bytes,
      fileName: 'test.png',
    ),
  ];
}

class _FakeClipboardImageRepository extends Fake
    implements ClipboardImageRepository {
  @override
  bool get isSupported => true;

  final FutureOr<ClipboardImageReadResult> Function()? _resultFactory;
  final ClipboardImageReadResult? _result;

  _FakeClipboardImageRepository.result(
    ClipboardImageReadResult result,
  ) : _result = result,
      _resultFactory = null;

  _FakeClipboardImageRepository.factory(
    FutureOr<ClipboardImageReadResult> Function() resultFactory,
  ) : _result = null,
      _resultFactory = resultFactory;

  @override
  Future<ClipboardImageReadResult> readImage() async {
    final result = _resultFactory != null ? await _resultFactory() : _result!;
    return result;
  }
}

class _TestProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'me', displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _TestPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

void registerChatJumpContrast() {
  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: the jump button stands below the timeline and shows two unread messages in ${theme.brightness.name}',
      (
        tester,
      ) async {
        final base = DateTime.utc(2026, 6, 30, 12);
        final messages = [
          for (var i = 0; i < 30; i++)
            RoomMessage(
              id: 'm$i',
              beaconId: 'b1',
              authorId: 'peer-1',
              author: const Profile(id: 'peer-1', displayName: 'Peer 1'),
              body: 'Message $i',
              createdAt: base.add(Duration(minutes: i)),
            ),
        ];
        await usePhoneSurface(tester);
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
              BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
            ],
            child: MaterialApp(
              locale: const Locale('ru'),
              theme: theme,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: MediaQuery(
                data: const MediaQueryData(size: kPhoneSurface),
                child: TenturaResponsiveScope(
                  child: Scaffold(
                    body: BasicChatBody(
                      messages: messages,
                      unreadCount: 2,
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

        final list = find.byType(ListView).first;
        final position =
            tester
                .state<ScrollableState>(
                  find
                      .descendant(of: list, matching: find.byType(Scrollable))
                      .first,
                )
                .position
              ..jumpTo(100);
        await tester.pumpAndSettle();
        final button = find.byType(FloatingActionButton);
        expect(
          tester.getRect(button).top,
          greaterThanOrEqualTo(tester.getRect(list).bottom),
        );
        // Messages end with the background, not in the middle of it.
        expect(
          tester.getRect(find.byType(TenturaChatBackground)).bottom,
          tester.getRect(list).bottom,
        );
        expect(position.pixels, 100);

        final badge = find
            .ancestor(
              of: find.text('2'),
              matching: find.byWidgetPredicate(
                (widget) => widget is Badge || widget is TenturaCountBadge,
              ),
            )
            .first;
        expect(
          tester.getRect(badge).overlaps(tester.getRect(button).inflate(16)),
          isTrue,
        );
        final fill = paintedMarkerFill(tester, badge);
        final ink = paintedMarkerLabel(tester, badge, '2');
        final fab = tester.widget<FloatingActionButton>(button);
        final surface =
            fab.backgroundColor ??
            theme.floatingActionButtonTheme.backgroundColor!;
        expect(tester.takeException(), isNull);
        expectMarkerContrast(fill, surface);
        expectMarkerContrast(fill, theme.scaffoldBackgroundColor);
        expect(
          (fill, ink),
          (theme.colorScheme.primary, theme.colorScheme.onPrimary),
        );
        expect(markerContrast(fill, ink!), greaterThanOrEqualTo(4.5));
      },
    );
  }
}

void main() {
  Future<void> pumpBasicChatBody(
    WidgetTester tester, {
    required double width,
  }) async {
    final message = RoomMessage(
      id: 'm1',
      beaconId: 'b1',
      authorId: 'other',
      author: const Profile(id: 'other', displayName: 'Alex'),
      body: 'A wide room message',
      createdAt: DateTime.utc(2026, 6, 30, 12),
    );

    await tester.binding.setSurfaceSize(Size(width, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(size: Size(width, 720)),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: BasicChatBody(
                  messages: [message],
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
    await tester.pump();
  }

  testWidgets('wide windows center chat list and composer in a 720px column', (
    tester,
  ) async {
    await pumpBasicChatBody(tester, width: 1400);

    expect(tester.getSize(find.byType(ListView)).width, 720);
    expect(tester.getTopLeft(find.byType(TextField)).dx, greaterThan(340));
  });

  testWidgets(
    'the chat background fills a wide pane behind the messages only',
    (tester) async {
      await pumpBasicChatBody(tester, width: 1400);

      final background = tester.getRect(find.byType(TenturaChatBackground));
      expect(background.left, 0);
      expect(background.right, 1400);
      expect(background.top, 0);
      expect(
        background.bottom,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byType(BeaconRoomComposer)).dy,
        ),
      );
      expect(
        find.descendant(
          of: find.byType(TenturaChatBackground),
          matching: find.byType(ListView),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('regular windows keep chat full panel width', (tester) async {
    await pumpBasicChatBody(tester, width: 720);

    expect(tester.getSize(find.byType(ListView)).width, 720);
  });

  testWidgets(
    'composer stays keyboard-enabled during visible room refresh with unvoted poll',
    (tester) async {
      const poll = RoomPollData(
        id: 'poll-1',
        question: 'Where should we meet?',
        totalVotes: 0,
        myVariantIds: [],
        variants: [
          RoomPollVariant(
            id: 'a',
            description: 'Option A',
            votesCount: 0,
          ),
          RoomPollVariant(
            id: 'b',
            description: 'Option B',
            votesCount: 0,
          ),
        ],
      );
      final message = RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: 'other',
        author: const Profile(id: 'other', displayName: 'Alex'),
        body: '',
        createdAt: DateTime.utc(2026, 6, 27, 12),
        linkedPollingId: poll.id,
        pollDataJson: poll.encode(),
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 720)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: BasicChatBody(
                    messages: [message],
                    myProfile: const Profile(id: 'me', displayName: 'Me'),
                    participants: const [],
                    isLoading: true,
                    imageRepository: ImageRepository(),
                    clipboardImageRepository: ClipboardImageRepository(),
                    enableComposerAttachments: false,
                    enableParticipantMentions: false,
                    onSend: (_, _) async => true,
                    onToggleReaction: (_, _) async {},
                    onVotePoll: (_, _, _, {score}) async {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);

      await tester.tap(find.text('Option A'));
      await tester.pump();
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.pump();

      expect(tester.testTextInput.isVisible, isTrue);
      await tester.pump(const Duration(milliseconds: 50));
    },
  );

  testWidgets('auto-scrolls to latest when own message is appended', (
    tester,
  ) async {
    final chatKey = GlobalKey<BasicChatBodyState>();
    final baseMessages = List<RoomMessage>.generate(
      40,
      (i) => RoomMessage(
        id: 'm$i',
        beaconId: 'b1',
        authorId: 'other',
        author: const Profile(id: 'other', displayName: 'Alex'),
        body: 'Background message $i',
        createdAt: DateTime.utc(2026, 6, 30, 12).add(Duration(minutes: i)),
      ),
    );

    Future<void> pumpMessages(List<RoomMessage> messages) async {
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 720)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: BasicChatBody(
                    key: chatKey,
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
      await tester.pump();
    }

    await pumpMessages(baseMessages);
    chatKey.currentState!.onRoomDataChangedForViewport(
      firstUnreadMessageId: null,
      messagesEmpty: false,
    );
    await tester.pumpAndSettle();

    final listScrollable = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Scrollable),
    );
    final before = tester.state<ScrollableState>(listScrollable).position
      ..jumpTo(0);
    await tester.pumpAndSettle();
    expect(before.pixels, lessThan(before.maxScrollExtent - 56));

    await pumpMessages([
      ...baseMessages,
      RoomMessage(
        id: 'local:new',
        beaconId: 'b1',
        authorId: 'me',
        author: const Profile(id: 'me', displayName: 'Me'),
        body: 'Just sent by me',
        createdAt: DateTime.utc(2026, 6, 30, 13),
      ),
    ]);
    await tester.pumpAndSettle();

    final after = tester.state<ScrollableState>(listScrollable).position;
    expect(after.pixels, closeTo(after.maxScrollExtent, 1));
    expect(find.textContaining('Just sent by me'), findsOneWidget);
  });

  testWidgets(
    'stays on the latest message when its attachments arrive after send',
    (tester) async {
      final chatKey = GlobalKey<BasicChatBodyState>();
      final baseMessages = List<RoomMessage>.generate(
        40,
        (i) => RoomMessage(
          id: 'm$i',
          beaconId: 'b1',
          authorId: 'other',
          author: const Profile(id: 'other', displayName: 'Alex'),
          body: 'Background message $i',
          createdAt: DateTime.utc(2026, 6, 30, 12).add(Duration(minutes: i)),
        ),
      );
      // The optimistic row carries only the caption; the image arrives with
      // the server row, so the newest message grows without the list growing.
      final sent = RoomMessage(
        id: 'srv-1',
        beaconId: 'b1',
        authorId: 'me',
        author: const Profile(id: 'me', displayName: 'Me'),
        body: 'Photo caption',
        createdAt: DateTime.utc(2026, 6, 30, 13),
      );

      Future<void> pumpMessages(List<RoomMessage> messages) async {
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
              BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: MediaQuery(
                data: const MediaQueryData(size: Size(390, 720)),
                child: TenturaResponsiveScope(
                  child: Scaffold(
                    body: BasicChatBody(
                      key: chatKey,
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
        await tester.pump();
      }

      await pumpMessages([...baseMessages, sent]);
      chatKey.currentState!.onRoomDataChangedForViewport(
        firstUnreadMessageId: null,
        messagesEmpty: false,
      );
      await tester.pumpAndSettle();

      final listScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      final before = tester.state<ScrollableState>(listScrollable).position;
      // Lazy-list extents are estimates; re-jump until the bottom sticks.
      for (var i = 0; i < 5; i++) {
        before.jumpTo(before.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      expect(before.pixels, closeTo(before.maxScrollExtent, 1));
      final extentBefore = before.maxScrollExtent;

      await pumpMessages([
        ...baseMessages,
        sent.copyWith(
          attachments: const [
            RoomMessageAttachment(
              id: 'a1',
              kind: BeaconRoomMessageAttachmentKind.image,
              position: 0,
              mime: 'image/jpeg',
              sizeBytes: 1,
              imageId: 'img-1',
              imageAuthorId: 'me',
            ),
          ],
        ),
      ]);
      await tester.pumpAndSettle();

      final after = tester.state<ScrollableState>(listScrollable).position;
      expect(after.maxScrollExtent, greaterThan(extentBefore + 100));
      expect(after.pixels, closeTo(after.maxScrollExtent, 1));
    },
  );

  Future<void> pumpComposerBody(
    WidgetTester tester, {
    required Future<bool> Function(
      String body,
      List<RoomPendingUpload> uploads,
    )
    onSend,
    ImageRepository? imageRepository,
    ClipboardImageRepository? clipboardImageRepository,
    double width = 1400,
    double height = 720,
    ThemeData? theme,
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool enableComposerAttachments = true,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
        ],
        child: MaterialApp(
          locale: locale,
          theme: theme ?? TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, height),
              textScaler: TextScaler.linear(textScale),
            ),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: BasicChatBody(
                  messages: const [],
                  myProfile: const Profile(id: 'me', displayName: 'Me'),
                  participants: const [],
                  isLoading: false,
                  imageRepository: imageRepository ?? _FakeImageRepository(),
                  clipboardImageRepository:
                      clipboardImageRepository ??
                      _FakeClipboardImageRepository.result(
                        const ClipboardImageReadResult.notFound(),
                      ),
                  enableComposerAttachments: enableComposerAttachments,
                  enableParticipantMentions: false,
                  onSend: onSend,
                  onToggleReaction: (_, _) async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('composer preserves draft when onSend returns false', (
    tester,
  ) async {
    await pumpComposerBody(
      tester,
      onSend: (_, uploads) async {
        expect(uploads.length, 1);
        return false;
      },
    );

    await tester.tap(find.byKey(const ValueKey('attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();

    const draft = 'draft text to keep';
    await tester.enterText(find.byType(TextField), draft);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text(draft), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BeaconRoomComposer),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
  });

  // #369: focus stayed on Attach, so a typed caption was lost and Space
  // reopened the menu.
  testWidgets('picking Photos moves focus to the message field', (
    tester,
  ) async {
    await pumpComposerBody(tester, onSend: (_, _) async => true);

    await tester.tap(find.byKey(const ValueKey('attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();

    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(BeaconRoomComposer),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('composer clears when onSend returns true', (tester) async {
    await pumpComposerBody(
      tester,
      onSend: (_, uploads) async {
        expect(uploads.length, 1);
        return true;
      },
    );

    await tester.tap(find.byKey(const ValueKey('attach')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'clear after send');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text('clear after send'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(BeaconRoomComposer),
        matching: find.byType(Image),
      ),
      findsNothing,
    );
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets(
    'typing :shortcode suggests emoji even with mentions off; Enter inserts',
    (tester) async {
      var sent = '';
      await pumpComposerBody(
        tester,
        onSend: (body, _) async {
          sent = body;
          return true;
        },
      );

      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.enterText(field, 'hi :smi');
      await tester.pumpAndSettle();

      expect(find.byType(EmojiSuggestionsOverlay), findsOneWidget);
      expect(find.text(':smile:'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      final controller = tester.widget<TextField>(field).controller!;
      expect(controller.text, 'hi 😄');
      expect(find.byType(EmojiSuggestionsOverlay), findsNothing);
      expect(sent, isEmpty);
    },
  );

  testWidgets('Escape closes emoji suggestions without changing text', (
    tester,
  ) async {
    await pumpComposerBody(tester, onSend: (_, _) async => true);

    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.enterText(field, ':hea');
    await tester.pumpAndSettle();
    expect(find.byType(EmojiSuggestionsOverlay), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(EmojiSuggestionsOverlay), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, ':hea');
  });

  group('emoji picker button', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Finder emojiButton() => find.byKey(TestIds.key(TestIds.roomEmojiButton));

    testWidgets('wide: popover inserts at the caret and stays open', (
      tester,
    ) async {
      await pumpComposerBody(tester, onSend: (_, _) async => true);
      final field = find.byType(TextField);
      await tester.enterText(field, 'hi ');
      await tester.pump();

      await tester.tap(emojiButton());
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPicker), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);

      await tester.tap(find.byIcon(Icons.tag_faces).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('😀', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'hi 😀');
      expect(find.byType(EmojiPicker), findsOneWidget);

      await tester.tap(emojiButton());
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPicker), findsNothing);
    });

    testWidgets(
      'wide: Escape closes the popover while the composer has focus',
      (
        tester,
      ) async {
        await pumpComposerBody(tester, onSend: (_, _) async => true);
        final field = find.byType(TextField);
        await tester.tap(field);
        await tester.enterText(field, 'hi');
        await tester.pump();

        await tester.tap(emojiButton());
        await tester.pumpAndSettle();
        expect(find.byType(EmojiPicker), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(EmojiPicker), findsNothing);
        expect(tester.widget<TextField>(field).controller!.text, 'hi');
      },
    );

    // #477: a first open landed on an empty Recent tab.
    testWidgets('opens on Smileys while no emoji has been used yet', (
      tester,
    ) async {
      await EmojiPickerUtils().clearRecentEmojis(
        key: GlobalKey<EmojiPickerState>(),
      );
      await pumpComposerBody(tester, onSend: (_, _) async => true);

      await tester.tap(emojiButton());
      await tester.pumpAndSettle();

      expect(find.text('Emoji you use will show up here'), findsNothing);
      expect(find.text('😀', findRichText: true), findsWidgets);
    });

    testWidgets('opens on Recent once an emoji has been used', (
      tester,
    ) async {
      await EmojiPickerUtils().clearRecentEmojis(
        key: GlobalKey<EmojiPickerState>(),
      );
      await EmojiPickerUtils().addEmojiToRecentlyUsed(
        key: GlobalKey<EmojiPickerState>(),
        emoji: const Emoji('🦊', 'fox face'),
      );
      await pumpComposerBody(tester, onSend: (_, _) async => true);

      await tester.tap(emojiButton());
      await tester.pumpAndSettle();

      expect(find.text('🦊', findRichText: true), findsOneWidget);
      expect(find.text('😀', findRichText: true), findsNothing);
    });

    testWidgets('compact: picker opens as a bottom sheet', (tester) async {
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        width: 400,
      );

      await tester.tap(emojiButton());
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(EmojiPicker),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.tag_faces).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('😀', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '😀',
      );
    });
  });

  group('shared composer controls', () {
    final en = lookupL10n(const Locale('en'));
    final field = find.byKey(TestIds.key(TestIds.roomMessageInput));
    final send = find.byKey(TestIds.key(TestIds.roomMessageSend));
    final sendAction = find.byWidgetPredicate(
      (widget) =>
          widget is OneNodeButton &&
          widget.identifier == TestIds.roomMessageSend,
    );

    Future<void> tapPasteMenuItem(WidgetTester tester) async {
      await tester.tap(find.byTooltip(en.beaconRoomAttachMenuTooltip));
      await tester.pumpAndSettle();
      final paste = find.text(en.beaconRoomAttachPasteImage).hitTestable();
      expect(paste, findsOneWidget);
      await tester.tap(paste);
    }

    testWidgets('paste image adds pending attachment via same path as Photos', (
      tester,
    ) async {
      final upload = RoomPendingUpload(
        bytes: testAttachmentPhoto().bytes,
        fileName: 'clipboard.png',
        mimeType: 'image/png',
      );
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        clipboardImageRepository: _FakeClipboardImageRepository.result(
          ClipboardImageReadResult.found(upload),
        ),
      );

      await tapPasteMenuItem(tester);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(BeaconRoomComposer),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
    });

    testWidgets('paste image with not found shows message and adds nothing', (
      tester,
    ) async {
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        clipboardImageRepository: _FakeClipboardImageRepository.result(
          const ClipboardImageReadResult.notFound(),
        ),
      );

      await tapPasteMenuItem(tester);
      await tester.pumpAndSettle();

      expect(
        find.text('No image on clipboard', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BeaconRoomComposer),
          matching: find.byType(Image),
        ),
        findsNothing,
      );
    });

    testWidgets(
      'paste image reports an oversized attachment without adding it',
      (
        tester,
      ) async {
        final oversized = RoomPendingUpload(
          bytes: Uint8List(kMaxRoomMessageAttachmentBytes + 1),
          fileName: 'clipboard.png',
          mimeType: 'image/png',
        );
        await pumpComposerBody(
          tester,
          onSend: (_, _) async => true,
          clipboardImageRepository: _FakeClipboardImageRepository.result(
            ClipboardImageReadResult.found(oversized),
          ),
        );

        await tapPasteMenuItem(tester);
        await tester.pumpAndSettle();

        const mb = kMaxRoomMessageAttachmentBytes ~/ (1024 * 1024);
        expect(
          find.text('Each file must be $mb MB or smaller.', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(BeaconRoomComposer),
            matching: find.byType(Image),
          ),
          findsNothing,
        );
      },
    );

    testWidgets('paste image read error shows message without crashing', (
      tester,
    ) async {
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        clipboardImageRepository: _FakeClipboardImageRepository.factory(
          () => throw StateError('permission denied'),
        ),
      );

      await tapPasteMenuItem(tester);
      await tester.pumpAndSettle();

      expect(
        find.text('Could not read clipboard', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BeaconRoomComposer),
          matching: find.byType(Image),
        ),
        findsNothing,
      );
    });

    testWidgets('the bar has no standalone paste image button', (tester) async {
      await pumpComposerBody(tester, onSend: (_, _) async => true);

      expect(find.byTooltip(en.beaconRoomAttachMenuTooltip), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == en.beaconRoomAttachPasteImage,
        ),
        findsNothing,
      );
      expect(find.text(en.beaconRoomAttachPasteImage), findsNothing);
    });

    testWidgets('attach menu offers Photos, Files, and Paste image', (
      tester,
    ) async {
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        clipboardImageRepository: _FakeClipboardImageRepository.result(
          const ClipboardImageReadResult.notFound(),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('attach')));
      await tester.pumpAndSettle();

      expect(find.text('Photos'), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text(en.beaconRoomAttachPasteImage), findsOneWidget);
    });

    for (final size in [const Size(390, 844), const Size(1440, 900)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'Send is a filled 48px circle and requires content '
          'at ${size.width.toInt()}x${size.height.toInt()} in ${brightness.name}',
          (tester) async {
            await pumpComposerBody(
              tester,
              onSend: (_, _) async => true,
              width: size.width,
              height: size.height,
              theme: brightness == Brightness.light
                  ? TenturaTheme.light()
                  : TenturaTheme.dark(),
            );
            expect(tester.widget<OneNodeButton>(sendAction).onTap, isNull);
            await tester.enterText(field, '  ');
            await tester.pumpAndSettle();
            expect(tester.widget<OneNodeButton>(sendAction).onTap, isNull);
            await tester.enterText(field, 'Hello');
            await tester.pumpAndSettle();
            expect(tester.widget<OneNodeButton>(sendAction).onTap, isNotNull);
            expect(tester.takeException(), isNull);
            final sendSize = tester.getSize(send);
            expect(sendSize.width, greaterThanOrEqualTo(48));
            expect(sendSize.height, sendSize.width);
            final primary = Theme.of(tester.element(send)).colorScheme.primary;
            final surfaces = tester.widgetList<Material>(
              find.descendant(of: send, matching: find.byType(Material)),
            );
            expect(
              surfaces,
              contains(
                isA<Material>()
                    .having((material) => material.color, 'fill', primary)
                    .having(
                      (material) => material.shape,
                      'shape',
                      isA<CircleBorder>(),
                    ),
              ),
            );
          },
        );
      }
    }

    testWidgets('the idle composer field is an inset pill without an outline', (
      tester,
    ) async {
      final theme = TenturaTheme.light();
      // The stock theme aliases these colors. Separate them to verify the
      // field follows the inset role rather than the Material container role.
      await pumpComposerBody(
        tester,
        onSend: (_, _) async => true,
        theme: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(
            surfaceContainerHigh: theme.colorScheme.errorContainer,
          ),
        ),
      );
      final decorator = find.descendant(
        of: field,
        matching: find.byType(InputDecorator),
      );
      final rendered = tester.widget<InputDecorator>(decorator);
      expect(rendered.isFocused, isFalse);
      final decoration = rendered.decoration;
      expect(decoration.filled, isTrue);
      final border = decoration.enabledBorder ?? decoration.border;
      expect(border?.borderSide ?? BorderSide.none, BorderSide.none);
      expect(decoration.fillColor, tester.element(decorator).tt.inset);
    });

    testWidgets(
      'Russian composer fits a small phone with a photo and counter',
      (
        tester,
      ) async {
        const ru = Locale('ru');
        final copy = lookupL10n(ru);
        await pumpComposerBody(
          tester,
          onSend: (_, _) async => true,
          width: kPhoneSurface.width,
          height: kPhoneSurface.height,
          locale: ru,
          textScale: 1.3,
        );
        await tester.tap(find.byTooltip(copy.beaconRoomAttachMenuTooltip));
        await tester.pumpAndSettle();
        await tester.tap(find.text(copy.beaconRoomAttachPickImages));
        await tester.pumpAndSettle();
        await tester.enterText(field, 'я' * 3200);
        await tester.pumpAndSettle();

        expect(find.byType(PendingAttachmentPreview), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(find.text('3200/4000'), findsOneWidget);
      },
    );
  });

  testWidgets(
    'unread divider is placed before firstUnreadMessageId, not a preceding pin',
    (tester) async {
      final base = DateTime.utc(2026, 6, 30, 12);
      final pin = RoomMessage(
        id: 'historical-pin',
        beaconId: 'b1',
        authorId: 'old-peer',
        author: const Profile(id: 'old-peer', displayName: 'Old'),
        body: 'Pinned historical row',
        createdAt: base.subtract(const Duration(hours: 1)),
      );
      final firstUnread = RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: 'peer-1',
        author: const Profile(id: 'peer-1', displayName: 'Peer'),
        body: 'First unread body',
        createdAt: base,
      );
      final secondUnread = RoomMessage(
        id: 'm2',
        beaconId: 'b1',
        authorId: 'peer-2',
        author: const Profile(id: 'peer-2', displayName: 'Peer 2'),
        body: 'Second unread body',
        createdAt: base.add(const Duration(minutes: 1)),
      );

      await tester.binding.setSurfaceSize(const Size(390, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 720)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: BasicChatBody(
                    messages: [
                      pin,
                      firstUnread,
                      secondUnread,
                    ],
                    myProfile: const Profile(id: 'me', displayName: 'Me'),
                    participants: const [],
                    isLoading: false,
                    imageRepository: ImageRepository(),
                    clipboardImageRepository: ClipboardImageRepository(),
                    enableComposerAttachments: false,
                    enableParticipantMentions: false,
                    onSend: (_, _) async => true,
                    onToggleReaction: (_, _) async {},
                    firstUnreadMessageId: 'm1',
                    unreadCount: 2,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(RoomUnreadDivider), findsOneWidget);

      final tiles = find.byType(RoomMessageTile);
      expect(tiles, findsNWidgets(3));

      final dividerY = tester.getTopLeft(find.byType(RoomUnreadDivider)).dy;
      final pinTileY = tester.getTopLeft(tiles.at(0)).dy;
      final firstUnreadTileY = tester.getTopLeft(tiles.at(1)).dy;

      expect(dividerY, greaterThan(pinTileY));
      expect(dividerY, lessThan(firstUnreadTileY));
    },
  );

  testWidgets(
    'kept unread band shows after the live unread state is read (#528)',
    (tester) async {
      final base = DateTime.utc(2026, 6, 30, 12);
      RoomMessage peer(String id, int minute) => RoomMessage(
        id: id,
        beaconId: 'b1',
        authorId: 'peer-1',
        author: const Profile(id: 'peer-1', displayName: 'Peer'),
        body: 'Body $id',
        createdAt: base.add(Duration(minutes: minute)),
      );

      await tester.binding.setSurfaceSize(const Size(390, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Widget chat({required bool band}) => MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 720)),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: BasicChatBody(
                  // Fits the viewport: the room opens at the bottom and
                  // the live unread state is already read.
                  messages: [peer('old', 0), peer('m1', 1), peer('m2', 2)],
                  myProfile: const Profile(id: 'me', displayName: 'Me'),
                  participants: const [],
                  isLoading: false,
                  imageRepository: ImageRepository(),
                  clipboardImageRepository: ClipboardImageRepository(),
                  enableComposerAttachments: false,
                  enableParticipantMentions: false,
                  onSend: (_, _) async => true,
                  onToggleReaction: (_, _) async {},
                  unreadBandMessageId: band ? 'm1' : null,
                  unreadBandCount: band ? 2 : 0,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(chat(band: true));
      await tester.pumpAndSettle();

      expect(find.byType(RoomUnreadDivider), findsOneWidget);
      expect(find.text('Unread · 2'), findsOneWidget);

      final tiles = find.byType(RoomMessageTile);
      final dividerY = tester.getTopLeft(find.byType(RoomUnreadDivider)).dy;
      expect(dividerY, greaterThan(tester.getTopLeft(tiles.at(0)).dy));
      expect(dividerY, lessThan(tester.getTopLeft(tiles.at(1)).dy));

      // The band goes when the viewer posts: what is under it eases up.
      final before = tester.getTopLeft(tiles.at(1)).dy;
      await tester.pumpWidget(chat(band: false));
      expect(tester.getTopLeft(tiles.at(1)).dy, closeTo(before, 1));
      await tester.pump(const Duration(milliseconds: 90));
      final halfway = tester.getTopLeft(tiles.at(1)).dy;
      await tester.pumpAndSettle();
      final after = tester.getTopLeft(tiles.at(1)).dy;
      expect(halfway, lessThan(before));
      expect(halfway, greaterThan(after));
      expect(find.byType(RoomUnreadDivider), findsNothing);
    },
  );

  testWidgets('the jump button stands under the messages, over none of them', (
    tester,
  ) async {
    final base = DateTime.utc(2026, 6, 30, 12);
    final messages = [
      for (var i = 0; i < 30; i++)
        RoomMessage(
          id: 'm$i',
          beaconId: 'b1',
          authorId: 'peer-1',
          author: const Profile(id: 'peer-1', displayName: 'Peer 1'),
          body: 'Message $i',
          createdAt: base.add(Duration(minutes: i)),
        ),
    ];
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 720)),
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

    final list = find.byType(ListView).first;
    final position =
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position
          ..jumpTo(100);
    await tester.pumpAndSettle();
    final button = find.byType(FloatingActionButton);
    expect(
      tester.getRect(button).top,
      greaterThanOrEqualTo(tester.getRect(list).bottom),
    );
    // Messages end with the background, not in the middle of it.
    expect(
      tester.getRect(find.byType(TenturaChatBackground)).bottom,
      tester.getRect(list).bottom,
    );
    expect(position.pixels, 100);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(position.pixels, closeTo(position.maxScrollExtent, 1));
  });

  testWidgets('scrollToMessage sets highlight notifier on the target id', (
    tester,
  ) async {
    final base = DateTime.utc(2026, 6, 30, 12);
    final messages = [
      RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: 'peer-1',
        author: const Profile(id: 'peer-1', displayName: 'Peer 1'),
        body: 'First message',
        createdAt: base,
      ),
      RoomMessage(
        id: 'm2',
        beaconId: 'b1',
        authorId: 'peer-2',
        author: const Profile(id: 'peer-2', displayName: 'Peer 2'),
        body: 'Second message',
        createdAt: base.add(const Duration(minutes: 1)),
      ),
    ];

    final bodyKey = GlobalKey<BasicChatBodyState>();

    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
          BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 720)),
            child: TenturaResponsiveScope(
              child: Scaffold(
                body: BasicChatBody(
                  key: bodyKey,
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

    final state = bodyKey.currentState!;
    state.onRoomDataChangedForViewport(
      firstUnreadMessageId: null,
      messagesEmpty: false,
    );
    await tester.pumpAndSettle();

    final ok = await state.scrollToMessage('m1');
    expect(ok, isTrue);
    expect(state.highlightedMessageId.value, 'm1');

    await state.scrollToMessage('m2');
    expect(state.highlightedMessageId.value, 'm2');

    await tester.pump(const Duration(milliseconds: 1300));
    expect(state.highlightedMessageId.value, isNull);
  });

  testWidgets(
    'successive scroll highlights keep the newer id until timer ends',
    (tester) async {
      final base = DateTime.utc(2026, 6, 30, 12);
      final messages = List.generate(
        2,
        (i) => RoomMessage(
          id: 'm$i',
          beaconId: 'b1',
          authorId: 'peer-$i',
          author: Profile(id: 'peer-$i', displayName: 'Peer $i'),
          body: 'Message $i',
          createdAt: base.add(Duration(minutes: i)),
        ),
      );

      final bodyKey = GlobalKey<BasicChatBodyState>();

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 720)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: BasicChatBody(
                    key: bodyKey,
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

      final state = bodyKey.currentState!;
      state.onRoomDataChangedForViewport(
        firstUnreadMessageId: null,
        messagesEmpty: false,
      );
      await tester.pumpAndSettle();

      await state.scrollToMessage('m0');
      await tester.pump(const Duration(milliseconds: 600));
      await state.scrollToMessage('m1');
      expect(state.highlightedMessageId.value, 'm1');

      await tester.pump(const Duration(milliseconds: 700));
      expect(state.highlightedMessageId.value, 'm1');

      await tester.pump(const Duration(milliseconds: 600));
      expect(state.highlightedMessageId.value, isNull);
    },
  );

  testWidgets('prunes message keys but retains pending jump target', (
    tester,
  ) async {
    final base = DateTime.utc(2026, 6, 30, 12);
    final kept = RoomMessage(
      id: 'kept',
      beaconId: 'b1',
      authorId: 'peer',
      author: const Profile(id: 'peer', displayName: 'Peer'),
      body: 'Kept row',
      createdAt: base,
    );
    final pending = RoomMessage(
      id: 'pending-jump',
      beaconId: 'b1',
      authorId: 'old',
      author: const Profile(id: 'old', displayName: 'Old'),
      body: 'Pending jump row',
      createdAt: base.subtract(const Duration(hours: 1)),
    );
    final removed = RoomMessage(
      id: 'removed',
      beaconId: 'b1',
      authorId: 'gone',
      author: const Profile(id: 'gone', displayName: 'Gone'),
      body: 'Removed row',
      createdAt: base.subtract(const Duration(hours: 2)),
    );

    final bodyKey = GlobalKey<BasicChatBodyState>();

    Future<void> pumpMessages(List<RoomMessage> messages, {String? pendingId}) {
      return tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _TestProfileCubit()),
            BlocProvider<PresenceCubit>.value(value: _TestPresenceCubit()),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 720)),
              child: TenturaResponsiveScope(
                child: Scaffold(
                  body: BasicChatBody(
                    key: bodyKey,
                    messages: messages,
                    pendingJumpMessageId: pendingId,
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
    }

    await pumpMessages([pending, removed, kept]);
    await tester.pumpAndSettle();

    final state = bodyKey.currentState!;
    expect(
      await state.scrollToMessage('pending-jump'),
      isTrue,
    );

    await pumpMessages([kept], pendingId: 'pending-jump');
    await tester.pump();

    expect(state.debugHasMessageKey('removed'), isFalse);
    expect(state.debugHasMessageKey('pending-jump'), isTrue);
    expect(
      await state.scrollToMessage('removed'),
      isFalse,
    );
  });
}
