// Issue #443: an empty Request room must not be a blank void — the chat
// column shows the design-system empty state (title `beaconRoomEmptyTitle`
// plus one line `beaconRoomEmptyBody` that points recipients at Questions,
// en+ru) while the composer stays usable. Loading, error and non-empty rooms
// keep their existing content and never show the empty state.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/phone_surface.dart';
import '../../support/request_card_localized_copy.dart';
import 'support/room_body_harness.dart';

const _key = 'beaconRoomEmptyTitle';
const _bodyKey = 'beaconRoomEmptyBody';
const _viewer = Profile(id: 'me', displayName: 'Me');

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

String _copy(String locale, [String key = _key]) {
  final value = _arb(locale)[key];
  expect(
    value,
    isA<String>(),
    reason: 'app_$locale.arb needs a "$key" entry (issue #443)',
  );
  return value as String;
}

void main() {
  group('Empty room copy follows the conversation type', () {
    const author = Profile(id: 'author', displayName: 'Alex');
    for (final language in ['en', 'ru']) {
      for (final (role, viewer) in [
        ('author', author),
        ('recipient', _viewer),
      ]) {
        testWidgets(
          'empty Questions speaks to the $role in $language without replacing Discussion or Post copy',
          (tester) async {
            final locale = Locale(language);
            final l10n = lookupL10n(locale);
            const discussionKey = Key('beaconRoomEmptyState');
            await pumpBeaconRoomBody(
              tester,
              locale: locale,
              roomState: roomBodyState(),
            );
            final discussion = find.byKey(discussionKey);
            expect(
              tester.widget<TenturaEmptyState>(discussion),
              isA<TenturaEmptyState>(),
            );
            expect(
              find.descendant(
                of: discussion,
                matching: find.text(l10n.beaconRoomEmptyTitle),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: discussion,
                matching: find.text(l10n.beaconRoomEmptyBody),
              ),
              findsOneWidget,
            );
            await tester.pumpWidget(const SizedBox.shrink());

            await pumpBeaconRoomBody(
              tester,
              locale: locale,
              roomState: roomBodyState(beaconId: 'post'),
              capabilities: const RoomCapabilities.post(),
              postRoot: const RoomPostRootPin(
                messageId: 'post-root',
                excerpt: 'Original post',
              ),
            );
            expect(
              find.text(
                language == 'ru' ? 'Ответов пока нет' : 'No replies yet',
              ),
              findsOneWidget,
            );
            expect(discussion, findsNothing);
            await tester.pumpWidget(const SizedBox.shrink());

            await pumpBeaconRoomBody(
              tester,
              locale: locale,
              width: kPhoneSurface.width,
              height: kPhoneSurface.height,
              capabilities: const RoomCapabilities.questions(),
              viewer: viewer,
              beaconAuthorId: author.id,
              beaconAuthor: author,
              roomState: roomBodyState(
                threadItemId: 'questions',
                myUserId: viewer.id,
              ),
            );
            final empty = find.byType(TenturaEmptyState);
            expect(empty, findsOneWidget);
            expect(find.text(l10n.beaconRoomEmptyTitle), findsNothing);
            expect(find.text(l10n.beaconRoomEmptyBody), findsNothing);
            expect(
              find.descendant(
                of: empty,
                matching: find.text(
                  RequestCardCopy.requestQuestionsEmptyTitle.text(locale),
                ),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: empty,
                matching: find.text(
                  RequestCardCopy.requestQuestionsEmptyBody.text(locale),
                ),
              ),
              findsOneWidget,
            );
            expect(find.text(l10n.postRoomEmptyReplies), findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('#443 empty Request room', () {
    test('empty-state copy exists in every locale and is translated', () {
      final en = _copy('en');
      final ru = _copy('ru');
      expect(en, contains('No messages yet'));
      expect(en.contains('\n'), isFalse, reason: 'one line of copy');
      expect(ru, isNot(en));
      expect(RegExp('[а-яА-ЯёЁ]').hasMatch(ru), isTrue);
      final body = _copy('en', _bodyKey);
      expect(body.contains('\n'), isFalse, reason: 'one line of copy');
      expect(body, contains('Questions'));
      expect(_copy('ru', _bodyKey), contains('Вопросы'));
    });

    testWidgets('desktop: empty loaded room shows the empty state', (
      tester,
    ) async {
      final copy = _copy('en');
      await pumpBeaconRoomBody(
        tester,
        width: 1280,
        height: 800,
        roomState: roomBodyState(),
      );
      await tester.pump();

      expect(find.text(copy), findsOneWidget);
      expect(find.text(_copy('en', _bodyKey)), findsOneWidget);
      // The composer is still there under the empty state.
      expect(find.byType(TextField), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile: empty loaded room shows the empty state in Russian', (
      tester,
    ) async {
      final ru = _copy('ru');
      await pumpBeaconRoomBody(
        tester,
        locale: const Locale('ru'),
        roomState: roomBodyState(),
      );
      await tester.pump();

      expect(find.text(ru), findsOneWidget);
      expect(find.text(_copy('en')), findsNothing);
    });

    testWidgets('a room with a message does not show the empty state', (
      tester,
    ) async {
      await pumpBeaconRoomBody(
        tester,
        roomState: roomBodyState(
          messages: [
            RoomMessage(
              id: 'm1',
              beaconId: 'b1',
              authorId: _viewer.id,
              author: _viewer,
              body: 'First coordination message',
              createdAt: DateTime.utc(2026, 10, 19, 12),
            ),
          ],
        ),
      );
      await pumpUntilViewportDone(tester);

      // The tile body is Text.rich with inline trailing meta, so match the
      // RichText by containment (same pattern as the b084 room-line tests).
      expect(
        find.textContaining('First coordination message', findRichText: true),
        findsWidgets,
      );
      expect(find.textContaining('No messages yet'), findsNothing);
    });

    testWidgets('a loading room shows the spinner, not the empty state', (
      tester,
    ) async {
      await pumpBeaconRoomBody(
        tester,
        roomState: roomBodyState().copyWith(status: const StateIsLoading()),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(find.textContaining('No messages yet'), findsNothing);
    });

    testWidgets('a failed load shows the error, not the empty state', (
      tester,
    ) async {
      await pumpBeaconRoomBody(
        tester,
        roomState: roomBodyState().copyWith(loadError: 'room load failed'),
      );
      await tester.pump();

      final l10n = lookupL10n(const Locale('en'));
      expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
      expect(find.text(l10n.screenLoadErrorUnknownTitle), findsOneWidget);
      expect(find.text(l10n.myWorkRetry), findsOneWidget);
      expect(find.text('room load failed'), findsNothing);
      expect(find.textContaining('No messages yet'), findsNothing);

      await tester.tap(find.text(l10n.beaconDetailsSection));
      await tester.pumpAndSettle();
      expect(find.text('room load failed'), findsOneWidget);
    });
  });
}
