import 'package:flutter/material.dart'
    show AppBar, Icons, Locale, Navigator, Size, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/room_message_list.req.gql.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/profile/data/gql/_g/profile_update.req.gql.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

/// `beacon_participant.room_access` of an admitted Post recipient.
const _roomAccessAdmitted = 3;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a Post sent to two people, answered by one, shows the author the reply '
    'and records one forward edge per recipient and the first-response claim',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);

      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('post-forward-reply'),
      );
      final aliceEmail = fixture.authorEmail;
      final aliceUserId = fixture.authorUserId;
      final bobEmail = fixture.helperEmails[0];
      final bobUserId = fixture.helperUserIds[0];
      final carolEmail = fixture.helperEmails[1];
      final carolUserId = fixture.helperUserIds[1];
      final postBody = uniqueRequestTitle('IT post forward reply');
      final replyText = uniqueRequestTitle('IT post reply');

      await logout(tester);
      await loginAs(tester, aliceEmail);
      final beaconId = await createPublishedPost(
        body: postBody,
        recipientIds: [bobUserId, carolUserId],
      );

      await runE2eStep('two forward edges leave the author', () async {
        expect(
          await fetchForwardEdgePairs(
            beaconId: beaconId,
            asEmail: aliceEmail,
            restoreEmail: aliceEmail,
          ),
          {'$aliceUserId->$bobUserId', '$aliceUserId->$carolUserId'},
        );
      });

      await runE2eStep('no first-response claim exists before a reply', () async {
        expect(
          await fetchPostFirstResponseUserIds(
            beaconId: beaconId,
            asEmail: aliceEmail,
            restoreEmail: aliceEmail,
          ),
          isEmpty,
        );
      });

      await runE2eStep(
        'author Details and Posts agree after a recipient opens in another session',
        () async {
          // Fresh QA accounts share the default display name. Name the two
          // recipients through the normal profile API so their rows can be
          // followed by visible identity, not merely by their count.
          const bobName = 'Bob recipient';
          const carolName = 'Carol recipient';
          for (final (email, id, name) in [
            (bobEmail, bobUserId, bobName),
            (carolEmail, carolUserId, carolName),
          ]) {
            final update = await postGraphQlAsUser(
              email: email,
              restoreEmail: aliceEmail,
              request: GProfileUpdateReq((b) => b.vars.displayName = name),
            );
            expect(((update['data'] as Map)['userUpdate'] as Map)['id'], id);
          }
          // On a wide window the details are a pane that is already open.
          tester.view.physicalSize =
              const Size(700, 1000) * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
          await goToDeepLink(tester, '$kPathBeaconView/$beaconId');
          final screen = find.byType(PostViewScreen);
          await pumpUntilVisible(tester, screen);
          final l10n = L10n.of(tester.element(screen))!;
          final details = find.byType(PostInfoSheet);
          Finder inDetails(Finder matching) =>
              find.descendant(of: details, matching: matching);
          Future<void> openDetails() async {
            await tapAndSettle(
              tester,
              find.descendant(
                of: find.descendant(of: screen, matching: find.byType(AppBar)),
                matching: find.byIcon(Icons.more_vert),
              ),
            );
            await tapAndSettle(tester, find.text(l10n.postMenuDetails));
            await pumpUntilVisible(tester, details);
          }

          final bob = inDetails(find.text(bobName));
          final carol = inDetails(find.text(carolName));
          await openDetails();
          final mounted = tester.element(details);
          final twoUnopened = inDetails(
            find.text(l10n.postParticipantsUnopened(2)),
          );
          final oneUnopened = inDetails(
            find.text(l10n.postParticipantsUnopened(1)),
          );
          await pumpUntilVisible(tester, twoUnopened);
          final beforeInPost = inDetails(
            find.text(l10n.postParticipantsInConversation(1)),
          );
          expect(
            beforeInPost,
            findsOneWidget,
            reason: 'only the author is in the Post initially',
          );
          expect(
            tester.getTopLeft(bob).dy,
            greaterThan(tester.getBottomLeft(twoUnopened).dy),
          );
          expect(
            tester.getTopLeft(carol).dy,
            greaterThan(tester.getBottomLeft(twoUnopened).dy),
          );

          // The group includes the author, so Bob's first open grows it from
          // one to two; Carol remains under the unopened heading.
          final afterInPost = inDetails(
            find.text(l10n.postParticipantsInConversation(2)),
          );
          void expectRecipientGroups() {
            expect(afterInPost, findsOneWidget);
            expect(oneUnopened, findsOneWidget);
            expect(
              tester.getTopLeft(bob).dy,
              greaterThan(tester.getBottomLeft(afterInPost).dy),
            );
            expect(
              tester.getBottomLeft(bob).dy,
              lessThanOrEqualTo(tester.getTopLeft(oneUnopened).dy),
            );
            expect(
              tester.getTopLeft(carol).dy,
              greaterThan(tester.getBottomLeft(oneUnopened).dy),
            );
          }

          // The recipient makes the same first-page request as their Post room.
          // The author stays mounted and receives the real server invalidation.
          final opened = await postGraphQlAsUser(
            email: bobEmail,
            restoreEmail: aliceEmail,
            request: GRoomMessageListReq((b) => b.vars.beaconId = beaconId),
          );
          expect((opened['data'] as Map)['RoomMessageList'], isNotEmpty);
          await pumpUntilVisible(
            tester,
            oneUnopened,
            label: 'one unopened recipient after Bob opens',
          );
          expect(tester.element(details), same(mounted));
          expect(twoUnopened, findsNothing);
          expectRecipientGroups();

          Navigator.of(mounted).pop();
          await pumpSettleBounded(tester);
          await openDetails();
          await pumpUntilVisible(tester, oneUnopened);
          expect(twoUnopened, findsNothing);
          expectRecipientGroups();
          final reopened = tester.element(details);
          expect(reopened, isNot(same(mounted)));
          final titled = inDetails(
            find.text(l10n.postMenuDetails),
          ).evaluate().isNotEmpty;
          Navigator.of(reopened).pop();
          await pumpSettleBounded(tester);

          await goToPath(tester, kPathConversations);
          final card = find.byWidgetPredicate(
            (w) => w is PostFeedCard && w.post.id == beaconId,
          );
          final listCount = find.descendant(
            of: card,
            matching: find.textContaining(
              l10n.postConversationNotOpened(1),
              findRichText: true,
            ),
          );
          await pumpUntilVisible(
            tester,
            listCount,
            label: 'the matching Posts card shows one unopened recipient',
          );
          expect(
            find.descendant(
              of: card,
              matching: find.textContaining(
                l10n.postConversationNotOpened(2),
                findRichText: true,
              ),
            ),
            findsNothing,
          );
          expect(
            titled,
            isTrue,
            reason:
                'the refreshed projection is shown in the titled Details surface',
          );
          tester.view.resetPhysicalSize();
          await pumpSettleBounded(tester);
        },
      );

      await logout(tester);
      await loginAs(tester, bobEmail);
      await goToDeepLink(tester, '$kPathBeaconView/$beaconId');
      await runE2eStep('recipient replies in the Post conversation', () async {
        expect(
          await fetchParticipantRoomAccess(
            beaconId: beaconId,
            userId: bobUserId,
            asEmail: bobEmail,
            restoreEmail: bobEmail,
          ),
          _roomAccessAdmitted,
        );
        await pumpUntilVisible(
          tester,
          find.byKey(TestIds.key(TestIds.roomMessageInput)),
        );
        // Sending is dropped until the room has loaded its messages.
        await pumpUntilVisible(
          tester,
          find.byWidgetPredicate(
            (w) => w is PostRootPinCard && w.rootMessage?.body == postBody,
          ),
        );
        await sendRoomMessage(tester, replyText);
      });

      await runE2eStep('the replying recipient holds exactly one claim row', () async {
        expect(
          await fetchPostFirstResponseUserIds(
            beaconId: beaconId,
            asEmail: aliceEmail,
            restoreEmail: bobEmail,
          ),
          [bobUserId],
        );
      });

      await logout(tester);
      await loginAs(tester, aliceEmail);
      await goToPath(tester, kPathInbox);
      await runE2eStep('author sees the first-responses row of this Post', () async {
        // The app locale follows the browser, so accept either headline.
        final headlines = [
          for (final code in ['ru', 'en'])
            (await L10n.delegate.load(Locale(code))).postRowFirstResponses,
        ];
        final row = find.byWidgetPredicate(
          (w) => w is PostAttentionRow && w.receipt.beaconId == beaconId,
        );
        await pumpUntilVisible(tester, row, label: 'row of the replied Post');
        expect(
          find.descendant(
            of: row,
            matching: find.byWidgetPredicate(
              (w) => w is Text && headlines.contains(w.data),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.textContaining(postBody)),
          findsWidgets,
        );
      });

      await runE2eStep('author sees the reply from Bob in the Post conversation', () async {
        await goToDeepLink(tester, '$kPathBeaconView/$beaconId');
        final tile = find.byWidgetPredicate(
          (w) =>
              w is RoomMessageTile &&
              w.message.beaconId == beaconId &&
              w.message.authorId == bobUserId &&
              w.message.body == replyText,
        );
        await pumpUntilVisible(tester, tile, label: 'Bob reply tile');
      });
    },
  );
}
