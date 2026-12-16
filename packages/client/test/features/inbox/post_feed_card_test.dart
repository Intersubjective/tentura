import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/remote_wire_harness.dart';

import 'post_feed_card_test_support.dart';
import 'posts_tab_wire_test_support.dart' show openMenuLabels;

Future<PostSummary> _loadPost(
  String? forwardedByName, {
  bool isAuthor = false,
}) async {
  late PostSummary post;
  await withRemoteWire(
    {
      'MyPosts': {
        '__typename': 'query_root',
        'myPosts': [
          {
            '__typename': 'v2_PostSummary',
            'id': 'Bpost00000001',
            'authorId': 'Uauthor000001',
            'authorName': 'QA Alice',
            'authorAvatar': '',
            'forwardedByName': forwardedByName,
            'rootImageUrl': null,
            'rootImageUrls': <String>[],
            'rootImageCount': 0,
            'rootExcerpt': 'Root message',
            'lastMessageExcerpt': null,
            'lastMessageIsRoot': false,
            'lastMessageAt': null,
            'lastActivityAt': '2030-01-01T00:00:00.000Z',
            'pinnedAt': null,
            'mutedUntil': null,
            'mutedForever': false,
            'unreadCount': 0,
            'participantCount': 1,
            'replyCount': 3,
            'notOpenedCount': 0,
            'myDeclinedForwardCount': 0,
            'previewParticipants': <Object>[],
            'isAuthor': isAuthor,
            'status': 0,
            'expiresAt': '2030-01-01T18:00:00.000Z',
          },
        ],
      },
    },
    <WireSent>[],
    (remote) async {
      post = (await PostsRepository(remote).myPosts()).single;
    },
  );
  return post;
}

Future<void> _pumpRow(
  WidgetTester tester,
  PostSummary post,
  Locale locale,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: TenturaResponsiveScope(
          child: postCardList(
            post,
            now: DateTime.utc(2030),
            onOpen: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => RelativeTimestampTicker.debugClock = () => DateTime.utc(2030));
  tearDown(() => RelativeTimestampTicker.debugClock = null);

  group('Draft card presentation', () {
    final now = DateTime.utc(2030);
    PostSummary draft(String excerpt) => PostSummary(
      id: 'Bdraft000001',
      authorId: 'Uauthor000001',
      authorName: 'QA Alice',
      rootExcerpt: excerpt,
      lastActivityAt: now.subtract(const Duration(hours: 2)),
      isAuthor: true,
      status: BeaconStatus.draft,
    );

    testWidgets(
      'a draft shows its edit age and offers tonal Continue and an Edit/Delete menu without a countdown',
      (
        tester,
      ) async {
        await tester.pumpWidget(postCardHost(draft('Saved text'), now: now));
        expect(find.text('Saved text'), findsOneWidget);
        expect(find.text('Draft'), findsOneWidget);
        expect(find.byType(TenturaLifetimePill), findsNothing);

        await tester.tap(find.byTooltip('Show menu'));
        await tester.pumpAndSettle();
        expect(openMenuLabels(tester), ['Edit', 'Delete']);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();

        final action = find.widgetWithText(FilledButton, 'Continue');
        expect(action, findsOneWidget);
        expect(find.byType(FilledButton), findsOneWidget);
        // Flutter does not expose a constructor discriminator. Check the
        // rendered tonal color roles instead of the widget's default style.
        final scheme = Theme.of(tester.element(action)).colorScheme;
        final painted = find.descendant(
          of: action,
          matching: find.byType(Material),
        );
        expect(painted, findsOneWidget);
        final material = tester.widget<Material>(painted);
        expect(material.color, scheme.secondaryContainer);
        expect(material.textStyle?.color, scheme.onSecondaryContainer);
        expect(cardCopy(find.byType(TenturaTechCard)), contains('edited '));
      },
    );

    testWidgets('a draft without an excerpt has a readable placeholder', (
      tester,
    ) async {
      await tester.pumpWidget(postCardHost(draft(''), now: now));
      expect(find.text('Untitled draft'), findsOneWidget);
    });
  });

  group('Post feed card attribution', () {
    const locale = Locale('en');
    const author = 'QA Alice';
    const direct = 'to you';
    const forwarded = 'via Joris';
    RegExp announces(String provenance) => RegExp(
      r'^(?!.*\bOpen\b)'
      '(?=.*$author)(?=.*$provenance)(?=.*Root message)'
      r'(?=.*18 hours left)(?=.*2 people · 3 replies).*$',
      dotAll: true,
    );

    testWidgets(
      'names the author separately from direct and forwarded provenance',
      (tester) async {
        final directPost = await tester.runAsync(() => _loadPost(null));
        final forwardedPost = await tester.runAsync(
          () => _loadPost('Joris'),
        );

        await _pumpRow(tester, directPost!, locale);
        expect(find.text(author), findsOneWidget);
        expect(find.textContaining(direct, findRichText: true), findsOneWidget);
        expect(
          find.textContaining(forwarded, findRichText: true),
          findsNothing,
        );
        expect(find.text('Your post'), findsNothing);

        await _pumpRow(tester, forwardedPost!, locale);
        expect(find.text(author), findsOneWidget);
        expect(
          find.textContaining(forwarded, findRichText: true),
          findsOneWidget,
        );
        expect(find.textContaining(direct, findRichText: true), findsNothing);
        expect(find.text('Your post'), findsNothing);
      },
    );

    testWidgets(
      'announces provenance or ownership, full lifetime, excerpt and totals apart from Open',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final directPost = await tester.runAsync(() => _loadPost(null));
          final forwardedPost = await tester.runAsync(
            () => _loadPost('Joris'),
          );
          final ownPost = await tester.runAsync(
            () => _loadPost(null, isAuthor: true),
          );

          await _pumpRow(tester, directPost!, locale);
          expect(
            find.bySemanticsLabel(
              announces(direct),
            ),
            findsOneWidget,
          );

          await _pumpRow(tester, forwardedPost!, locale);
          expect(
            find.bySemanticsLabel(
              announces(forwarded),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(RegExp(RegExp.escape(direct))),
            findsNothing,
          );

          await _pumpRow(tester, ownPost!, locale);
          expect(find.bySemanticsLabel(announces('Your post')), findsOneWidget);
          expect(
            find.bySemanticsLabel(RegExp(r'\bvia\b|\bto you\b')),
            findsNothing,
          );
          final open = find.widgetWithText(TextButton, 'Open');
          expect(open, findsOneWidget);
          final openNode = tester.getSemantics(open);
          expect(openNode.label, 'Open');
          expect(openNode.flagsCollection.isButton, isTrue);
        } finally {
          semantics.dispose();
        }
      },
    );
  });
}
