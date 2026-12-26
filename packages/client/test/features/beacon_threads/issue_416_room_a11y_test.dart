// #416: screen-reader names in a room. A read mark is announced once, poll
// bars say which option and how many votes they show, a photo has alt text,
// and the author avatar is "<Name>, open profile", not the initials.
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/domain/room_message_receipt.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_receipt_glyph.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/a11y_spoken.dart';
import '../../support/range_poll_wire_fixture.dart';

const _viewer = Profile(id: 'viewer', displayName: 'Me');
const _helper = Profile(id: 'u-helper', displayName: 'Helper Two');

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: _viewer);

  @override
  Stream<ProfileState> get stream => const Stream<ProfileState>.empty();
}

class _MockPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      const Stream<Map<String, UserPresenceStatus>>.empty();
}

Widget _host(Widget child, {Locale locale = const Locale('en')}) =>
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
        BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
      ],
      child: MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 700)),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: SingleChildScrollView(child: child),
            ),
          ),
        ),
      ),
    );

RoomMessageAttachment _photo({String fileName = ''}) => RoomMessageAttachment(
  id: 'a1',
  kind: BeaconRoomMessageAttachmentKind.image,
  position: 0,
  mime: 'image/jpeg',
  sizeBytes: 1,
  imageId: 'img-1',
  imageAuthorId: 'u-helper',
  fileName: fileName,
);

void main() {
  group('read mark is announced once', () {
    testWidgets('Sent is one phrase, not label plus an equal tooltip', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          const RoomMessageReceiptGlyph(
            receipt: RoomMessageReceipt(state: RoomMessageReceiptState.sent),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(spokenCount('Sent'), 1, reason: spokenNodes().join(' | '));
      handle.dispose();
    });

    testWidgets('Read by 2 people is one phrase', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          const RoomMessageReceiptGlyph(
            receipt: RoomMessageReceipt(
              state: RoomMessageReceiptState.read,
              readerIds: ['reader-a', 'reader-b'],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        spokenCount('Read by 2 people'),
        1,
        reason: spokenNodes().join(' | '),
      );
      // The glyph keeps its visual tooltip for mouse users.
      expect(find.byType(Tooltip), findsWidgets);
      handle.dispose();
    });

    testWidgets('a whole own message announces its read mark once', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          RoomMessageTile(
            message: RoomMessage(
              id: 'm1',
              beaconId: 'b1',
              authorId: _viewer.id,
              author: _viewer,
              body: 'See you there',
              createdAt: DateTime(2026, 10, 9, 23, 28),
            ),
            myProfile: _viewer,
            receipt: const RoomMessageReceipt(
              state: RoomMessageReceiptState.read,
              readerIds: ['reader-a'],
            ),
            onToggleReaction: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        spokenCount('Read by 1 person'),
        1,
        reason: spokenNodes().join(' | '),
      );
      handle.dispose();
    });
  });

  group('a poll result is spoken', () {
    RoomPollData results(PollType type) => RoomPollData.tryParse(
      jsonEncode({
        'id': 'poll-results',
        'question': 'Which day?',
        'pollType': type.name,
        'myVariantIds': ['sat'],
        'totalVotes': 3,
        'variants': [
          {
            'id': 'sat',
            'description': 'Saturday',
            'votesCount': 2,
            'avgScore': type == PollType.range ? 4.2 : null,
            if (type == PollType.range) ...ownScoreFields(5),
          },
          {
            'id': 'sun',
            'description': 'Sunday',
            'votesCount': 1,
            'avgScore': type == PollType.range ? 3.5 : null,
          },
        ],
      }),
    )!;

    for (final type in PollType.values) {
      for (final (locale, two, one, own) in [
        (const Locale('en'), '2 votes', '1 vote', 'your rating: 5'),
        (const Locale('ru'), '2 голоса', '1 голос', 'ваша оценка: 5'),
      ]) {
        testWidgets(
          '${type.name}: one announcement per option with its value and vote '
          'count (${locale.languageCode})',
          (tester) async {
            final handle = tester.ensureSemantics();
            try {
              await tester.pumpWidget(
                _host(
                  RoomPollCard(poll: results(type), onVote: (_, {score}) {}),
                  locale: locale,
                ),
              );
              await tester.pumpAndSettle();

              final range = type == PollType.range;
              final nodes = spokenNodes();
              for (final (option, value, count) in [
                ('Saturday', range ? '4.2' : '67%', two),
                ('Sunday', range ? '3.5' : '33%', one),
              ]) {
                final spoken = nodes.where((text) => text.contains(option));
                expect(spoken, hasLength(1), reason: nodes.join(' | '));
                expect(spoken.single, contains(value));
                expect(spoken.single, contains(count));
                // A single vote is not read with a plural noun.
                expect(
                  spoken.single,
                  isNot(matches(RegExp(r'\b1 (votes|голоса|голосов)'))),
                );
                expect(
                  spoken.single.contains(own),
                  range && option == 'Saturday',
                  reason: spoken.single,
                );
              }
            } finally {
              handle.dispose();
            }
          },
        );
      }
    }
  });

  group('a rating bar is spoken', () {
    RoomPollData rangePoll({
      int? mine,
      bool voted = false,
      String variant = 'Range item A',
    }) => RoomPollData.tryParse(
      jsonEncode({
        'id': 'poll-range',
        'question': 'How useful?',
        'pollType': 'range',
        'myVariantIds': [if (voted && mine == null) 'b' else if (voted) 'a'],
        'totalVotes': voted ? 3 : 0,
        'variants': [
          {
            'id': 'a',
            'description': variant,
            'votesCount': voted ? 3 : 0,
            'avgScore': voted ? 3.5 : null,
            ...ownScoreFields(mine),
          },
          if (voted && mine == null)
            {
              'id': 'b',
              'description': 'Another variant',
              'votesCount': 1,
              'avgScore': 4.0,
              ...ownScoreFields(4),
            },
        ],
      }),
    )!;

    Future<void> pumpRange(
      WidgetTester tester,
      RoomPollData poll, {
      Locale locale = const Locale('en'),
    }) async {
      await tester.pumpWidget(
        _host(
          RoomPollCard(poll: poll, onVote: (_, {score}) {}),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
    }

    SemanticsData segment(String label) {
      final nodes = find.semantics.byLabel(label).evaluate();
      expect(nodes, hasLength(1), reason: spokenNodes().join(' | '));
      return nodes.single.getSemanticsData();
    }

    for (final (locale, of, variant) in [
      (const Locale('en'), 'of', 'Range item A'),
      (const Locale('ru'), 'из', 'Вариант А'),
    ]) {
      testWidgets(
        'five buttons named with variant and value (${locale.languageCode})',
        (tester) async {
          final handle = tester.ensureSemantics();
          try {
            await pumpRange(
              tester,
              rangePoll(variant: variant),
              locale: locale,
            );

            for (var value = 1; value <= 5; value++) {
              final data = segment('$variant, $value $of 5');
              expect(data.flagsCollection.isButton, isTrue);
              expect(data.flagsCollection.isSelected, isNot(Tristate.isTrue));
              expect(data.hasAction(SemanticsAction.tap), isTrue);
            }
          } finally {
            handle.dispose();
          }
        },
      );
    }

    testWidgets('the tap action sets a score and clears the selected one', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpRange(tester, rangePoll());
        List<int> selected() => [
          for (var value = 1; value <= 5; value++)
            if (segment(
                  'Range item A, $value of 5',
                ).flagsCollection.isSelected ==
                Tristate.isTrue)
              value,
        ];

        final four = find.semantics.byLabel('Range item A, 4 of 5');
        expect(four, findsOne);
        tester.semantics.tap(four);
        await tester.pumpAndSettle();
        expect(selected(), [4]);

        tester.semantics.tap(four);
        await tester.pumpAndSettle();
        expect(selected(), isEmpty);
      } finally {
        handle.dispose();
      }
    });

    for (final (locale, of, variant, count) in [
      (const Locale('en'), 'of', 'Range item A', '3 votes'),
      (const Locale('ru'), 'из', 'Вариант А', '3 голоса'),
    ]) {
      for (final mine in [2, null]) {
        testWidgets(
          'a result is one node with count, average and '
          '${mine == null ? 'no own score' : 'the own score'} '
          '(${locale.languageCode})',
          (tester) async {
            final handle = tester.ensureSemantics();
            try {
              await pumpRange(
                tester,
                rangePoll(mine: mine, voted: true, variant: variant),
                locale: locale,
              );

              expect(
                find.semantics.byLabel(RegExp('^$variant, [1-5] $of 5\$')),
                findsNothing,
              );
              final nodes = spokenNodes();
              final results = nodes.where((text) => text.contains(variant));
              expect(results, hasLength(1), reason: nodes.join(' | '));
              final result = results.single;
              expect(
                result,
                isNot(contains('How useful?')),
                reason:
                    'The result is a separate announcement from the poll question.',
              );
              final countPattern = RegExp('${RegExp.escape(count)}|\\(3\\)');
              final averagePattern = RegExp(r'3\.5(?!/)');
              expect(result, matches(countPattern));
              expect(result, matches(averagePattern));
              final rest = result
                  .replaceFirst(variant, '')
                  .replaceFirst(countPattern, '')
                  .replaceFirst(averagePattern, '');
              final scores = RegExp(
                r'\b[1-5]\b',
              ).allMatches(rest).map((m) => m[0]);
              expect(scores, mine == null ? isEmpty : contains('$mine'));
            } finally {
              handle.dispose();
            }
          },
        );
      }
    }
  });

  group('a photo has alt text', () {
    // The exact wording after "Photo" is the implementer's (a camera file
    // name like IMG_1234.jpg is noise); the alt must start with "Photo".
    bool startsWithPhoto(String text, String word) =>
        text.split('\n').any((line) => line.trimLeft().startsWith(word));

    testWidgets('a named photo is announced as a Photo', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          RoomMessageInlineImageAlbum(
            attachments: [_photo(fileName: 'couch.jpg')],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final spoken = spokenNodes();
      expect(
        spoken.where((text) => startsWithPhoto(text, 'Photo')),
        hasLength(1),
        reason: spoken.join(' | '),
      );
      expect(spokenCount('Image gallery'), 0);
      handle.dispose();
    });

    testWidgets('a photo without a file name is still announced as a Photo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(RoomMessageInlineImageAlbum(attachments: [_photo()])),
      );
      await tester.pumpAndSettle();

      final spoken = spokenNodes();
      expect(
        spoken.where((text) => startsWithPhoto(text, 'Photo')),
        hasLength(1),
        reason: spoken.join(' | '),
      );
      expect(spokenCount('Image gallery'), 0);
      handle.dispose();
    });

    testWidgets('the alt text is localized', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          RoomMessageInlineImageAlbum(
            attachments: [_photo(fileName: 'couch.jpg')],
          ),
          locale: const Locale('ru'),
        ),
      );
      await tester.pumpAndSettle();

      final spoken = spokenNodes();
      expect(
        spoken.where((text) => startsWithPhoto(text, 'Фото')),
        hasLength(1),
        reason: spoken.join(' | '),
      );
      expect(spokenCount('Image gallery'), 0);
      handle.dispose();
    });

    testWidgets('an unnamed photo is localized too', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          RoomMessageInlineImageAlbum(attachments: [_photo()]),
          locale: const Locale('ru'),
        ),
      );
      await tester.pumpAndSettle();

      final spoken = spokenNodes();
      expect(
        spoken.where((text) => startsWithPhoto(text, 'Фото')),
        hasLength(1),
        reason: spoken.join(' | '),
      );
      handle.dispose();
    });
  });

  group('the author avatar is named after the person', () {
    testWidgets('it reads <Name>, open profile, not the initials', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          RoomMessageTile(
            message: RoomMessage(
              id: 'm2',
              beaconId: 'b1',
              authorId: _helper.id,
              author: _helper,
              body: 'I can bring chairs',
              createdAt: DateTime(2026, 10, 9, 23, 28),
            ),
            myProfile: _viewer,
            onToggleReaction: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final named = find.semantics.byPredicate(
        (node) =>
            !node.isMergedIntoParent &&
            node.getSemanticsData().label.contains(
              'Helper Two, open profile',
            ),
      );
      expect(named, findsOne, reason: spokenNodes().join(' | '));
      expect(
        named.evaluate().single.getSemanticsData().hasAction(
          SemanticsAction.tap,
        ),
        isTrue,
      );
      expect(spokenLines(), isNot(contains('HT')));
      handle.dispose();
    });
  });
}
