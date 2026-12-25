// Post reading, details, recovery, forwarding, and room actions.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_unavailable_body.dart';
import 'package:tentura/features/constellation/ui/util/constellation_focus_request.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/post_view/ui/widget/post_action.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura/features/post_view/ui/widget/post_participants_list.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/confirm_flow.dart';
import '../../support/shared_confirm_expectations.dart';
import '../../support/menu_item_label_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../beacon_threads/support/post_root_presentation_matcher.dart';
import '../beacon_threads/support/room_body_harness.dart';
import 'support/post_screen_harness.dart';

/// Short replies after the root, enough to scroll it off screen.
List<RoomMessage> _longConversation(int count) => [
  fixturePostRootMessage(),
  for (var i = 0; i < count; i++)
    RoomMessage(
      id: 'Mreply$i',
      beaconId: postFixtureId,
      authorId: postFixtureOther.id,
      author: postFixtureOther,
      body: 'Ответ номер $i',
      createdAt: postFixtureCreatedAt.add(Duration(minutes: i + 1)),
    ),
];

ForwardEdge _edge({
  required Profile sender,
  required Profile recipient,
  required String note,
}) => ForwardEdge(
  id: 'E-${sender.id}-${recipient.id}',
  beaconId: postFixtureId,
  createdAt: postFixtureCreatedAt,
  note: note,
  sender: sender,
  recipient: recipient,
);

class _PostMembership extends Fake implements PostMembershipRepository {
  final calls = <(PostAction, String)>[];

  @override
  Future<void> postClose(String beaconId) async =>
      calls.add((PostAction.closeNow, beaconId));

  @override
  Future<void> postLeave(String beaconId) async =>
      calls.add((PostAction.leave, beaconId));
}

/// Mints post invites in memory and records the ones dropped again (#715).
class _FakeInvitationRepository extends Fake implements InvitationRepository {
  final List<String?> createdFor = [];
  final List<String> deleted = [];

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) async {
    createdFor.add(beaconId);
    return InvitationEntity(
      id: 'Ipostinvite01',
      beaconId: beaconId,
      createdAt: postFixtureCreatedAt,
      updatedAt: postFixtureCreatedAt,
    );
  }

  @override
  Future<void> deleteById(String id) async => deleted.add(id);
}

Finder _inAppBar(Finder f) =>
    find.descendant(of: find.byType(AppBar), matching: f);

Finder _titleText([String label = 'Пост']) => _inAppBar(find.text(label));

Future<void> _openOverflow(WidgetTester tester) async {
  final button = _inAppBar(find.byIcon(Icons.more_vert));
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// ⋮ → «О посте».
Future<void> _openInfo(WidgetTester tester) async {
  await _openOverflow(tester);
  await tester.tap(find.text('О посте'));
  await _settle(tester);
  expect(find.byType(PostInfoSheet), findsOneWidget);
}

/// Taps [target] inside «О посте», scrolling it into view first.
Future<void> _tapInSheet(WidgetTester tester, Finder target) async {
  final inSheet = find.descendant(
    of: find.byType(PostInfoSheet),
    matching: target,
  );
  await tester.ensureVisible(inSheet);
  await tester.pump();
  await tester.tap(inSheet);
  await _settle(tester);
}

Finder _confirmDialog() => find.byType(AlertDialog);

Finder _inDialog(Finder f) =>
    find.descendant(of: _confirmDialog(), matching: f);

Future<void> _tapDialogConfirm(WidgetTester tester) async {
  await tester.tap(_inDialog(find.byType(FilledButton)));
  await _settle(tester);
}

Future<void> _tapDialogCancel(WidgetTester tester) async {
  await tester.tap(_inDialog(find.byType(TextButton)));
  await _settle(tester);
}

/// 🔕 in the app bar: the emoji itself or a "notifications off" icon.
Finder _mutedIndicator() => _inAppBar(
  find.byWidgetPredicate(
    (w) =>
        (w is Text && (w.data?.contains('🔕') ?? false)) ||
        (w is Icon &&
            const <IconData>[
              Icons.notifications_off,
              Icons.notifications_off_outlined,
              Icons.notifications_off_rounded,
              Icons.notifications_off_sharp,
            ].contains(w.icon)),
  ),
);

Finder _stripExcerptText() => find.descendant(
  of: find.byType(BasicChatBody),
  matching: find.textContaining(postFixtureBody, findRichText: true),
);

Finder _rootBubbleText() => find.descendant(
  of: find.byType(ListView),
  matching: find.descendant(
    of: find.byType(RoomMessageTextBody),
    matching: find.textContaining(postFixtureBody, findRichText: true),
  ),
);

void main() {
  final l10n = lookupL10n(const Locale('ru'));

  _postReadingTests();

  for (final language in ['en', 'ru']) {
    for (final author in ['Ann', null]) {
      testWidgets(
        'Unavailable Post uses distinct localized copy and recovery actions '
        '($language, ${author == null ? 'unknown' : 'known'} author)',
        (tester) async {
          final locale = Locale(language);
          final translations = lookupL10n(locale);
          final sent = <WireSent>[];
          const readOperation = 'BeaconFetchById';
          Iterable<Object?> requestedPosts() => sent
              .where((call) => call.operationName == readOperation)
              .map((call) => call.variables['id']);
          var readable = author != null;

          Future<void> waitForReads(int count) async {
            for (var i = 0; i < 50 && requestedPosts().length < count; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump(const Duration(milliseconds: 20));
            }
            await tester.pumpAndSettle();
            expect(requestedPosts(), List.filled(count, postFixtureId));
          }

          await tester.runAsync(() async {
            await withRemoteWire(
              const {},
              sent,
              (remote) async {
                final realtime = TestRealtimeSyncPort();
                final repository = BeaconRepository(remote, realtime);
                addTearDown(realtime.dispose);
                addTearDown(repository.dispose);
                final post = await pumpPostScreen(
                  tester,
                  beacon: fixturePost(),
                  viewer: postFixtureReader,
                  surface: kPhoneSurface,
                  locale: locale,
                  wireRepository: repository,
                  expectRoom: readable,
                );
                expect(requestedPosts(), [postFixtureId]);
                var reads = 1;
                if (author != null) {
                  expect(post.cubit.state.beacon.author.shownName, author);
                  // The author is known from the earlier successful load.
                  // The missing Post response contains no author data.
                  readable = false;
                  realtime.emitChange(
                    const RealtimeEntityChange(
                      kind: RealtimeEntityKind.beacon,
                      aggregateId: postFixtureId,
                      operation: RealtimeOperation.update,
                      source: RealtimeChangeSource.serverInvalidation,
                    ),
                  );
                  await waitForReads(++reads);
                }
                expect(tester.takeException(), isNull);

                final empty = find.byType(BeaconUnavailableBody);
                expect(empty, findsOneWidget);
                Finder inside(Finder matching) =>
                    find.descendant(of: empty, matching: matching);
                expect(
                  inside(
                    find.text(
                      language == 'ru' ? 'Пост недоступен' : 'Post unavailable',
                    ),
                  ),
                  findsOneWidget,
                );
                expect(
                  inside(find.text(translations.postViewUnavailableBody)),
                  findsOneWidget,
                );
                expect(
                  find.text(translations.beaconHudBeaconUnavailable),
                  findsNothing,
                );
                expect(
                  find.text(translations.beaconViewUnavailableBody),
                  findsNothing,
                );
                expect(
                  _titleText(language == 'ru' ? 'Пост' : 'Post'),
                  findsNothing,
                );
                expect(find.byIcon(Icons.north_east), findsNothing);
                expect(find.byIcon(Icons.more_vert), findsNothing);
                final authorLine = find.descendant(
                  of: find.byType(PostViewScreen),
                  matching: find.byType(TenturaMetaText),
                );
                expect(
                  authorLine,
                  author == null ? findsNothing : findsOneWidget,
                );
                if (author != null) {
                  expect(
                    find.descendant(
                      of: authorLine,
                      matching: find.text(
                        translations.beaconViewAuthorLine(author),
                      ),
                    ),
                    findsOneWidget,
                  );
                }
                final glyph = inside(find.byIcon(Icons.error_outline));
                expect(glyph, findsOneWidget);
                expect(
                  tester.widget<Icon>(glyph).color,
                  tester.element(glyph).tt.danger,
                );

                final retry = inside(find.byKey(TenturaEmptyState.actionKey));
                expect(
                  find.descendant(
                    of: retry,
                    matching: find.text(translations.myWorkRetry),
                  ),
                  findsOneWidget,
                );
                await tester.tap(retry);
                await waitForReads(++reads);
                expect(post.navigator.named('leavePostDetail'), isEmpty);

                final back = inside(
                  find.widgetWithText(
                    TenturaTextAction,
                    translations.beaconViewErrorGoBack,
                  ),
                );
                expect(back, findsOneWidget);
                await tester.tap(back);
                await tester.pumpAndSettle();
                expect(post.navigator.named('leavePostDetail'), hasLength(1));
                expect(requestedPosts(), List.filled(reads, postFixtureId));
              },
              responseFor: (call) async {
                expect(call.operationName, readOperation);
                return {
                  '__typename': 'query_root',
                  'beacon_by_pk': readable ? readablePostWire(author!) : null,
                  'blocked_request_author': <Object>[],
                };
              },
            ).timeout(const Duration(seconds: 15));
          });
        },
      );
    }
  }

  group('Post bar keeps Request UI out', () {
    testWidgets('the title names the Post screen, not its contents', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      expect(_titleText(), findsOneWidget);
      expect(
        _inAppBar(find.textContaining(postFixtureBody, findRichText: true)),
        findsNothing,
      );
      expect(
        _inAppBar(find.textContaining(postFixtureAuthor.shownName)),
        findsNothing,
      );
    });

    testWidgets('has no tabs and none of the Request HUD', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      // Positive anchor: the screen has its Post app bar.
      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TenturaPrimaryTabBar), findsNothing);
      expect(find.byType(TenturaUnderlineTabs), findsNothing);
      expect(find.byType(BeaconOperationalHeaderCard), findsNothing);
      expect(find.byType(BeaconNowSurface), findsNothing);
      expect(find.byType(BeaconPeopleTabBody), findsNothing);
      expect(find.byType(HudLabeledMultiline), findsNothing);
    });

    testWidgets('does not pin a NOW line even if the room has a plan line', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        roomState: BeaconRoomState(
          beaconId: postFixtureId,
          updatedAt: postFixtureCreatedAt,
          currentLine: 'Встречаемся у моста в 10',
        ),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(find.byType(HudLabeledMultiline), findsNothing);
      expect(find.text(l10n.beaconHudNowLabel), findsNothing);
      expect(find.textContaining('Встречаемся у моста в 10'), findsNothing);
    });

    testWidgets('the bar stays clear while the menu offers to unmute', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        summary: fixturePostSummary(mutedUntil: DateTime.utc(2999)),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsNothing);
      await _openOverflow(tester);
      expect(find.textContaining('Включить звук'), findsOneWidget);
    });

    testWidgets('the bar stays clear while the menu offers to mute', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsNothing);
      await _openOverflow(tester);
      expect(find.text('${l10n.postMenuMute} ›'), findsOneWidget);
    });

    testWidgets('the bar stays clear after the mute expires', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        summary: fixturePostSummary(mutedUntil: DateTime.utc(2000)),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsNothing);
      await _openOverflow(tester);
      expect(find.text('${l10n.postMenuMute} ›'), findsOneWidget);
    });
  });

  group('Post bar title leaves room for actions', () {
    for (final (label, surface) in [
      ('desktop', const Size(1280, 800)),
      ('phone', const Size(390, 844)),
    ]) {
      testWidgets(
        '$label: the author and excerpt belong to the root, not the bar',
        (tester) async {
          await pumpPostScreen(
            tester,
            beacon: fixturePost(),
            viewer: postFixtureReader,
            surface: surface,
          );
          expect(_titleText(), findsOneWidget);
          for (final text in [postFixtureAuthor.shownName, postFixtureBody]) {
            expect(
              _inAppBar(find.textContaining(text, findRichText: true)),
              findsNothing,
            );
            expect(
              find.descendant(
                of: find.byType(PostRootPinCard),
                matching: find.text(text, findRichText: true),
              ),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('desktop: a muted, pinned Post still fits the bar', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        surface: const Size(1280, 800),
        summary: PostSummary(
          id: postFixtureId,
          authorId: postFixtureAuthor.id,
          authorName: postFixtureAuthor.displayName,
          rootExcerpt: postFixtureBody * 6,
          lastActivityAt: postFixtureCreatedAt,
          mutedForever: true,
          pinnedAt: postFixtureCreatedAt,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(_titleText(), findsOneWidget);
      expect(_mutedIndicator(), findsNothing);
      expect(_inAppBar(find.byIcon(Icons.push_pin_outlined)), findsNothing);
      expect(_inAppBar(find.byIcon(Icons.push_pin)), findsNothing);
    });

    testWidgets(
      'in English the participant count belongs to the root, not the bar',
      (tester) async {
        await pumpPostScreen(
          tester,
          beacon: fixturePost(),
          viewer: postFixtureReader,
          surface: const Size(1280, 800),
          locale: const Locale('en'),
        );
        expect(_titleText('Post'), findsOneWidget);
        expect(_inAppBar(find.textContaining('2 participants')), findsNothing);
        expect(
          find.descendant(
            of: find.byType(PostRootPinCard),
            matching: find.text('2 people · Can be forwarded'),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('Post root keeps the whole lifetime label visible', () {
    setUpAll(loadBundledBodyFont);
    final now = postFixtureCreatedAt;
    setUp(() => RelativeTimestampTicker.debugClock = () => now);
    tearDown(() => RelativeTimestampTicker.debugClock = null);
    const longAuthor = Profile(
      id: 'Uauthor',
      displayName: 'Alexandria Catherine Montgomery-Wellington',
    );

    Future<void> checkLifetime(
      WidgetTester tester, {
      required double width,
      required bool archived,
      required Locale locale,
      required Profile author,
    }) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(viewerCanForward: true).copyWith(
          author: author,
          expiresAt: now.add(const Duration(days: 2)),
          status: archived ? BeaconStatus.closed : BeaconStatus.open,
        ),
        viewer: postFixtureReader,
        surface: Size(width, 667),
        locale: locale,
        clock: () => now,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final copy = lookupL10n(locale);
      final label = archived
          ? copy.postArchivedMarker
          : copy.postRemainingDays(2);
      expect(_inAppBar(find.text(label)), findsNothing);
      final root = find.byType(PostRootPinCard);
      final pill = find.descendant(
        of: root,
        matching: find.byType(TenturaLifetimePill),
      );
      final text = find.descendant(of: pill, matching: find.text(label));
      expect(text, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
        isFalse,
      );
      final name = find.descendant(
        of: root,
        matching: find.text(author.shownName),
      );
      expect(name, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
        isFalse,
      );
      expect(tester.getRect(name).overlaps(tester.getRect(pill)), isFalse);
    }

    for (final width in [320.0, 375.0]) {
      for (final locale in [const Locale('en'), const Locale('ru')]) {
        for (final archived in [false, true]) {
          testWidgets(
            'at ${width.toInt()} px in ${locale.languageCode} the '
            '${archived ? 'archived' : 'active'} lifetime fits with a long author name',
            (tester) => checkLifetime(
              tester,
              width: width,
              archived: archived,
              locale: locale,
              author: longAuthor,
            ),
          );
        }
      }
    }

    testWidgets(
      'desktop displays the full author and countdown in the root',
      (tester) => checkLifetime(
        tester,
        width: 1280,
        archived: false,
        locale: const Locale('en'),
        author: postFixtureAuthor,
      ),
    );
  });

  group('Post entry points and participant count', () {
    // The author has no participant row of their own (#417).
    testWidgets('the root counts the author even without a participant row', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        locale: const Locale('en'),
      );

      expect(find.text('2 people · Can be forwarded'), findsOneWidget);
    });

    testWidgets('does not count the author twice', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
        locale: const Locale('en'),
      );

      expect(find.text('1 person · Can be forwarded'), findsOneWidget);
    });

    testWidgets('tapping the title opens «О посте»', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      expect(_titleText(), findsOneWidget);
      await tester.tap(_titleText());
      await _settle(tester);

      expect(find.byType(PostInfoSheet), findsOneWidget);
    });

    testWidgets('↗ forwards when the viewer can forward', (tester) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(viewerCanForward: true),
        viewer: postFixtureReader,
      );
      final before = h.navigations;

      await tester.tap(_inAppBar(find.byIcon(Icons.north_east)));
      await _settle(tester);

      expect(h.navigations, greaterThan(before));
    });

    testWidgets('has no ↗ when the viewer cannot forward', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      expect(_inAppBar(find.byIcon(Icons.north_east)), findsNothing);
    });
  });

  group('Post overflow menu', () {
    void expectMenuTones(WidgetTester tester, String destructiveLabel) {
      final rows = <(Widget?, String, bool)>[];
      for (final (label, destructive) in [
        ('О посте', false),
        (destructiveLabel, true),
      ]) {
        final text = find.text(label);
        final item = find.ancestor(
          of: text,
          matching: find.byWidgetPredicate(
            (widget) => widget is PopupMenuItem<PostAction>,
          ),
        );
        expect(text, findsOneWidget);
        expect(item, findsOneWidget);
        final scheme = Theme.of(tester.element(text)).colorScheme;
        expect(
          tester.widget<Text>(text).style?.color,
          destructive ? scheme.error : scheme.onSurface,
          reason: label,
        );
        rows.add((
          tester.widget<PopupMenuItem<Object?>>(item).child,
          label,
          destructive,
        ));
      }
      for (final (child, label, destructive) in rows) {
        expectSharedMenuItemLabel(
          child,
          label: label,
          destructive: destructive,
        );
      }
    }

    testWidgets(
      'uses shared Delete labels and dispatches once only after confirmation',
      (
        tester,
      ) async {
        final sent = <WireSent>[];
        await tester.runAsync(() async {
          await withRemoteWire(
            const {},
            sent,
            (remote) async {
              final realtime = TestRealtimeSyncPort();
              final repository = BeaconRepository(remote, realtime);
              addTearDown(realtime.dispose);
              addTearDown(repository.dispose);
              final harness = await pumpPostScreen(
                tester,
                beacon: fixturePost(),
                viewer: postFixtureAuthor,
                surface: kPhoneSurface,
                wireRepository: repository,
              );
              expect(sent.map((call) => call.variables['id']), [postFixtureId]);
              await _openOverflow(tester);
              expectMenuTones(tester, l10n.postMenuDelete);
              for (final confirm in [false, true]) {
                await tester.tap(find.text(l10n.postMenuDelete));
                await _settle(tester);
                await expectSharedConfirm(
                  tester,
                  title: l10n.postDeleteConfirmTitle,
                  cancelLabel: l10n.buttonCancel,
                  confirmLabel: l10n.beaconRoomDeleteMessageConfirmAction,
                  destructive: true,
                );
                final colors = captureDestructiveColors(
                  tester,
                  l10n.beaconRoomDeleteMessageConfirmAction,
                );
                expect(colors.actual, colors.expected);
                expect(sent, hasLength(1));
                if (confirm) {
                  final result = harness.effects.effects.first;
                  await _tapDialogConfirm(tester);
                  expect(await result, isA<NavigateBack>());
                } else {
                  await _tapDialogCancel(tester);
                  expect(_confirmDialog(), findsNothing);
                  expect(sent, hasLength(1));
                  await _openOverflow(tester);
                }
              }
              expect(sent.map((call) => call.operationName), [
                'BeaconFetchById',
                'BeaconDeleteById',
              ]);
            },
            responseFor: (call) async {
              if (call.operationName == 'BeaconDeleteById') {
                expect(call.variables['id'], postFixtureId);
                return {
                  '__typename': 'mutation_root',
                  'beaconDeleteById': true,
                };
              }
              expect(call.operationName, 'BeaconFetchById');
              return {
                '__typename': 'query_root',
                'beacon_by_pk': readablePostWire(postFixtureAuthor.displayName),
                'blocked_request_author': <Object>[],
              };
            },
          ).timeout(const Duration(seconds: 15));
        });
      },
    );

    testWidgets(
      'uses shared menu labels for the addressee’s Leave and About actions',
      (
        tester,
      ) async {
        await pumpPostScreen(
          tester,
          beacon: fixturePost(),
          viewer: postFixtureReader,
          viewerRole: BeaconParticipantRoleBits.addressee,
          surface: kPhoneSurface,
        );
        await _openOverflow(tester);
        expectMenuTones(tester, l10n.postMenuLeave);
      },
    );

    for (final (action, menuLabel, title, confirmLabel, viewer, destructive)
        in [
          (
            PostAction.closeNow,
            l10n.postActionCloseNow,
            l10n.postCloseNowConfirmTitle,
            l10n.postActionCloseNow,
            postFixtureAuthor,
            true,
          ),
          (
            PostAction.leave,
            l10n.postMenuLeave,
            l10n.postLeaveConfirmTitle,
            l10n.postLeaveConfirmAction,
            postFixtureReader,
            false,
          ),
        ]) {
      testWidgets('$menuLabel runs once after confirm and not on cancel', (
        tester,
      ) async {
        final membership = _PostMembership();
        await pumpPostScreen(
          tester,
          beacon: fixturePost(),
          viewer: viewer,
          viewerRole: viewer == postFixtureReader
              ? BeaconParticipantRoleBits.addressee
              : null,
          surface: kPhoneSurface,
          membershipRepository: membership,
        );
        for (final confirm in [false, true]) {
          await _openOverflow(tester);
          await tester.tap(find.text(menuLabel));
          await _settle(tester);
          expect(membership.calls, isEmpty);
          await expectSharedConfirm(
            tester,
            title: title,
            cancelLabel: l10n.buttonCancel,
            confirmLabel: confirmLabel,
            destructive: destructive,
          );
          if (confirm) {
            await _tapDialogConfirm(tester);
          } else {
            await _tapDialogCancel(tester);
          }
          final tapped = confirm ? confirmLabel : l10n.buttonCancel;
          expect(
            _confirmDialog(),
            findsNothing,
            reason: 'after tapping $tapped',
          );
          expect(
            membership.calls,
            confirm ? [(action, postFixtureId)] : isEmpty,
            reason: 'after tapping $tapped',
          );
        }
      });
    }

    testWidgets('keeps «О посте», mute, pin and «Жалоба» for a member', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openOverflow(tester);

      expect(find.text('О посте'), findsOneWidget);
      expect(find.text('Заглушить ›'), findsOneWidget);
      expect(find.text('Закрепить в «Постах»'), findsOneWidget);
      expect(find.text('Жалоба'), findsOneWidget);
      // #715: the participants are one tap away from ⋮ too.
      expect(find.text('Участники'), findsOneWidget);
      for (final moved in [
        'Граф пересылок',
        'Показать на поле',
        'Переслать',
        'Удалить пост',
      ]) {
        expect(find.text(moved), findsNothing, reason: moved);
      }
    });

    testWidgets('#715 «Участники» opens «О посте» at the participants', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openOverflow(tester);

      await tester.tap(find.text('Участники'));
      await _settle(tester);

      expect(find.byType(PostInfoSheet), findsOneWidget);
      final participants = find.byKey(PostInfoSheet.participantsKey);
      expect(participants, findsOneWidget);
      expect(
        find.descendant(
          of: participants,
          matching: find.widgetWithText(TenturaSectionHeader, 'Люди'),
        ),
        findsOneWidget,
      );
      // Scrolled into view, not just built below the fold.
      final sheet = tester.getRect(find.byType(PostInfoSheet));
      final heading = tester.getRect(
        find.widgetWithText(TenturaSectionHeader, 'Люди'),
      );
      expect(sheet.contains(heading.center), isTrue);
    });

    testWidgets('«Жалоба» opens the complaint form for the Post', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openOverflow(tester);

      await tester.tap(find.text('Жалоба'));
      await _settle(tester);

      expect(
        h.effects.emitted.whereType<NavigatePush>().map(
          (e) => Uri.parse(e.path).path,
        ),
        contains('/complaint/$postFixtureId'),
      );
    });

    testWidgets('author sees «Удалить пост» and no «Жалоба»', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await _openOverflow(tester);

      expect(find.text('Удалить пост'), findsOneWidget);
      expect(find.text('Жалоба'), findsNothing);
    });

    testWidgets('«Удалить пост» asks «Удалить пост?» first', (tester) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await _openOverflow(tester);

      await tester.tap(find.text('Удалить пост'));
      await _settle(tester);

      expect(find.text('Удалить пост?'), findsOneWidget);
      expect(h.room.deletedMessageIds, isEmpty);
    });
  });

  group('«О посте»', () {
    testWidgets('the shortcuts fit a narrow phone with large text', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        surface: const Size(320, 700),
        textScale: 1.6,
      );
      expect(tester.takeException(), isNull);
      await _openInfo(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('На поле'), findsOneWidget);
    });

    testWidgets('lists the participants and links the forwarding graph', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openInfo(tester);

      expect(find.widgetWithText(TenturaSectionHeader, 'Люди'), findsOneWidget);
      // The author's row carries the «автор» note.
      expect(find.text('Автор'), findsOneWidget);
      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(
        find.text('Участники могут пересылать этот пост другим людям.'),
        findsOneWidget,
      );
    });

    testWidgets('«О посте» participant rows have no inline trust switch', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openInfo(tester);

      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('«Как пост дошёл до людей» opens the forwarding graph', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openInfo(tester);

      await _tapInSheet(tester, find.text('Как пост дошёл до людей'));

      expect(
        h.effects.emitted.whereType<NavigatePush>().map((e) => e.path),
        contains('/graph/forwards/$postFixtureId?kind=post'),
      );
    });

    testWidgets('«На поле» opens the field focused on the Post', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      addTearDown(ConstellationFocusRequest.instance.take);
      await _openInfo(tester);

      await _tapInSheet(tester, find.text('На поле'));

      expect(
        h.effects.emitted.whereType<NavigatePush>().map((e) => e.path),
        contains('/home/constellation'),
      );
      expect(ConstellationFocusRequest.instance.pending.value, postFixtureId);
    });

    testWidgets('offers «Переслать» only when the viewer can forward', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );
      await _openInfo(tester);

      expect(find.text('Переслать'), findsNothing);
      expect(find.textContaining('Позвать'), findsNothing);
    });

    testWidgets('«Переслать» opens the forward flow', (tester) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(viewerCanForward: true),
        viewer: postFixtureReader,
      );
      await _openInfo(tester);
      final before = h.navigations;

      await _tapInSheet(tester, find.text('Переслать'));

      expect(h.navigations, greaterThan(before));
    });

    testWidgets('#715 «Позвать» opens the post invite dialog itself', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(viewerCanForward: true),
        viewer: postFixtureReader,
      );
      // pumpPostScreen resets the locator; the invite flow resolves this lazily.
      final invitations = _FakeInvitationRepository();
      GetIt.I.registerSingleton<InvitationRepository>(invitations);
      await _openInfo(tester);
      final before = h.router.pushCount;

      await _tapInSheet(tester, find.text('Позвать'));
      final dialog = find.byType(ShareCodeDialog);
      for (var i = 0; i < 20 && dialog.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('Пригласите человека посмотреть этот пост'),
        ),
        findsOneWidget,
      );
      expect(invitations.createdFor, [postFixtureId]);
      expect(
        h.router.pushCount,
        before,
        reason: 'no detour through the Forward screen',
      );
      expect(
        h.navigator.named('forwardBeacon'),
        isEmpty,
        reason: 'no detour through the Forward screen',
      );

      // Closing an unused invite asks before revoking it.
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(TextButton, 'Закрыть'),
        ),
      );
      await _settle(tester);
      expect(dialog, findsNothing);
      expect(invitations.deleted, isEmpty);
      final confirm = find.widgetWithText(
        TenturaConfirmDialog,
        l10n.forwardInviteDiscardTitle,
      );
      expect(confirm, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: confirm,
          matching: find.text(l10n.forwardInviteDiscardConfirm),
        ),
      );
      await _settle(tester);
      expect(invitations.deleted, ['Ipostinvite01']);
    });

    testWidgets('author sees «Удалить пост» and no in-place conversion', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await _openInfo(tester);

      // The in-place Post→Request conversion is gone (budding E1).
      expect(find.text('Превратить в запрос'), findsNothing);
      expect(find.text('Удалить пост'), findsOneWidget);
      expect(find.text('Жалоба'), findsNothing);
    });
  });

  group('allowing forwarding of a closed Post', () {
    final closed = fixturePost(forwardPolicy: BeaconForwardPolicyValue.closed);

    Future<void> openAllowForwardingConfirm(WidgetTester tester) async {
      await _openInfo(tester);
      await _tapInSheet(tester, find.text('Разрешить пересылку'));
    }

    testWidgets('author of a closed Post sees «Разрешить пересылку»', (
      tester,
    ) async {
      await pumpPostScreen(tester, beacon: closed, viewer: postFixtureAuthor);
      await _openInfo(tester);

      expect(find.text('Только автор может позвать людей.'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsOneWidget);
    });

    testWidgets('a non-author of a closed Post does not', (tester) async {
      await pumpPostScreen(tester, beacon: closed, viewer: postFixtureReader);
      await _openInfo(tester);

      expect(find.text('Только автор может позвать людей.'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });

    testWidgets('the author of an open Post does not see it', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await _openInfo(tester);

      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });

    testWidgets(
      'shared confirmation explains irreversible forwarding and sends only on confirm',
      (tester) async {
        final h = await pumpPostScreen(
          tester,
          beacon: closed,
          viewer: postFixtureAuthor,
        );
        await openAllowForwardingConfirm(tester);

        await expectSharedConfirm(
          tester,
          title: l10n.postAllowForwardingTitle,
          cancelLabel: l10n.buttonCancel,
          confirmLabel: l10n.postAllowForwardingAction,
          destructive: false,
        );
        expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
        expect(
          _inDialog(
            find.text(
              'Любой участник сможет переслать пост людям из своего круга, '
              'и они смогут участвовать. Выключить это будет нельзя.',
            ),
          ),
          findsOneWidget,
        );
        expect(_inDialog(find.text('Разрешить')), findsOneWidget);
        expect(_inDialog(find.text('Отмена')), findsOneWidget);
        expect(h.repository.openForwardingCalls, isEmpty);
        await _tapDialogCancel(tester);
        expect(_confirmDialog(), findsNothing);
        expect(h.repository.openForwardingCalls, isEmpty);
        await openAllowForwardingConfirm(tester);
        await _tapDialogConfirm(tester);
        expect(h.repository.openForwardingCalls, [postFixtureId]);
      },
    );

    testWidgets('opens forwarding only after the author confirms', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: closed,
        viewer: postFixtureAuthor,
      );
      await openAllowForwardingConfirm(tester);

      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
      expect(h.repository.openForwardingCalls, isEmpty);

      await _tapDialogConfirm(tester);

      expect(h.repository.openForwardingCalls, [postFixtureId]);
    });

    testWidgets('cancelling the confirm leaves forwarding closed', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: closed,
        viewer: postFixtureAuthor,
      );
      await openAllowForwardingConfirm(tester);
      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);

      await _tapDialogCancel(tester);

      expect(h.repository.openForwardingCalls, isEmpty);
    });

    testWidgets('once forwarding is open the action goes away (one-way)', (
      tester,
    ) async {
      await pumpPostScreen(tester, beacon: closed, viewer: postFixtureAuthor);
      await openAllowForwardingConfirm(tester);
      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
      await _tapDialogConfirm(tester);
      await tester.pump(const Duration(milliseconds: 500));

      await _openInfo(tester);

      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });
  });

  group('pinned root strip', () {
    testWidgets('shows the root excerpt in the card, not as a bubble', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
      );

      expect(_stripExcerptText(), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('tapping the collapsed strip expands the card at the top', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        messages: _longConversation(40),
      );

      final messageList = find
          .descendant(
            of: find.byType(BasicChatBody),
            matching: find.byType(ListView),
          )
          .first;
      for (var i = 0; i < 4; i++) {
        await tester.fling(messageList, const Offset(0, -3000), 8000);
        await tester.pump(const Duration(seconds: 2));
      }

      expect(_rootBubbleText(), findsNothing);
      expect(
        find.byKey(const Key('PostRootPinCard.collapsed')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('PostRootPinCard.collapsed')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('PostRootPinCard.expanded')), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('names who forwarded the Post to the viewer and their note', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        forwardEdges: [
          _edge(
            sender: postFixtureOther,
            recipient: postFixtureAuthor,
            note: 'совсем другое',
          ),
          _edge(
            sender: const Profile(id: 'Umaria', displayName: 'Мария'),
            recipient: postFixtureReader,
            note: 'ты же хотел',
          ),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Мария переслал(а) вам: «ты же хотел»',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('совсем другое'), findsNothing);
    });

    testWidgets('has no forwarded line when nobody forwarded it to the '
        'viewer', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        forwardEdges: [
          _edge(
            sender: postFixtureReader,
            recipient: postFixtureOther,
            note: 'посмотри',
          ),
        ],
      );

      expect(_stripExcerptText(), findsOneWidget);
      expect(find.textContaining('переслал(а) вам'), findsNothing);
    });

    testWidgets('has no forwarded line for the author', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
        forwardEdges: [
          _edge(
            sender: postFixtureAuthor,
            recipient: postFixtureReader,
            note: 'ты же хотел',
          ),
        ],
      );

      expect(_stripExcerptText(), findsOneWidget);
      expect(find.textContaining('переслал(а) вам'), findsNothing);
    });

    // #667: the author's own send to a recipient starts the chat; it is not
    // a forward, and the strip does not repeat the root bubble.
    testWidgets('says the author started the chat when the author sent it '
        'to the viewer', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        forwardEdges: [
          _edge(
            sender: postFixtureAuthor,
            recipient: postFixtureReader,
            note: '',
          ),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('переслал(а)'), findsNothing);
      expect(_rootBubbleText(), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    testWidgets('in English: «Theo sent you this post», no forward', (
      tester,
    ) async {
      const theo = Profile(id: 'Uauthor', displayName: 'Theo');
      await pumpPostScreen(
        tester,
        beacon: fixturePost().copyWith(author: theo),
        viewer: postFixtureReader,
        locale: const Locale('en'),
        forwardEdges: [
          _edge(sender: theo, recipient: postFixtureReader, note: ''),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Theo sent you this post',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('forwarded this to you'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    // #667 review: the author's personal note on the send was dropped.
    testWidgets('keeps the author note next to sent you this post', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        forwardEdges: [
          _edge(
            sender: postFixtureAuthor,
            recipient: postFixtureReader,
            note: 'ты же хотел',
          ),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост: «ты же хотел»',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('переслал(а)'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    testWidgets('in English the author note follows the started line', (
      tester,
    ) async {
      const theo = Profile(id: 'Uauthor', displayName: 'Theo');
      await pumpPostScreen(
        tester,
        beacon: fixturePost().copyWith(author: theo),
        viewer: postFixtureReader,
        locale: const Locale('en'),
        forwardEdges: [
          _edge(
            sender: theo,
            recipient: postFixtureReader,
            note: 'thought of you',
          ),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Theo sent you this post: “thought of you”',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('forwarded this to you'), findsNothing);
    });

    testWidgets('tapping the started line expands the card at the top', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        messages: _longConversation(40),
        forwardEdges: [
          _edge(
            sender: postFixtureAuthor,
            recipient: postFixtureReader,
            note: '',
          ),
        ],
      );

      final messageList = find
          .descendant(
            of: find.byType(BasicChatBody),
            matching: find.byType(ListView),
          )
          .first;
      for (var i = 0; i < 4; i++) {
        await tester.fling(messageList, const Offset(0, -3000), 8000);
        await tester.pump(const Duration(seconds: 2));
      }
      expect(_rootBubbleText(), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост',
            findRichText: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('PostRootPinCard.expanded')), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('a real forward after the author still says who forwarded it', (
      tester,
    ) async {
      await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureReader,
        forwardEdges: [
          _edge(
            sender: postFixtureAuthor,
            recipient: postFixtureOther,
            note: '',
          ),
          _edge(
            sender: postFixtureOther,
            recipient: postFixtureReader,
            note: '',
          ),
        ],
      );

      expect(find.textContaining('Дима переслал(а) вам'), findsOneWidget);
      expect(find.textContaining('отправил(а) вам этот пост'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });
  });

  group('deleting the root message', () {
    Future<void> openRootActions(WidgetTester tester) async {
      final body = find.byType(RoomMessageTextBody);
      await tester.longPressAt(
        tester.getTopLeft(body.first) + const Offset(8, 8),
      );
      await _settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
    }

    Finder deleteAction() => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byIcon(Icons.delete_outline),
    );

    // The sheet also offers «Оформить запрос» now, so delete can sit below the
    // fold of the scrollable sheet.
    Future<void> tapDelete(WidgetTester tester) async {
      await tester.ensureVisible(deleteAction());
      await tester.tap(deleteAction());
    }

    testWidgets('asks «Удалить пост?» before the Post root is deleted', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await openRootActions(tester);

      expect(deleteAction(), findsOneWidget);
      await tapDelete(tester);
      await _settle(tester);

      expect(find.text('Удалить пост?'), findsOneWidget);
      expect(h.room.deletedMessageIds, isEmpty);
    });

    testWidgets('deletes the root only after the author confirms', (
      tester,
    ) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await openRootActions(tester);
      await tapDelete(tester);
      await _settle(tester);
      expect(find.text('Удалить пост?'), findsOneWidget);

      await _tapDialogConfirm(tester);

      expect(h.room.deletedMessageIds, [postFixtureRootId]);
    });

    testWidgets('cancelling keeps the Post', (tester) async {
      final h = await pumpPostScreen(
        tester,
        beacon: fixturePost(),
        viewer: postFixtureAuthor,
      );
      await openRootActions(tester);
      await tapDelete(tester);
      await _settle(tester);
      expect(find.text('Удалить пост?'), findsOneWidget);

      await _tapDialogCancel(tester);

      expect(h.room.deletedMessageIds, isEmpty);
    });
  });
}

/// The fixed chat header is the part of the chat layout before the message
/// list. Find it from the two rendered branches, without assuming the root
/// card is itself the outermost header widget.
Finder _roomHeader(Finder root, Finder messageList) {
  final listBranches = <Element, Element>{};
  var listBranch = messageList.evaluate().single;
  listBranch.visitAncestorElements((ancestor) {
    listBranches[ancestor] = listBranch;
    listBranch = ancestor;
    return true;
  });

  final headerBranches = <Element>{};
  var rootBranch = root.evaluate().single;
  rootBranch.visitAncestorElements((ancestor) {
    final listChild = listBranches[ancestor];
    if (listChild == null) {
      rootBranch = ancestor;
      return true;
    }
    var beforeList = true;
    ancestor.visitChildren((child) {
      if (child == listChild) beforeList = false;
      if (beforeList) headerBranches.add(child);
    });
    return false;
  });
  expect(headerBranches, contains(rootBranch));
  return find.byElementPredicate(headerBranches.contains);
}

void _postReadingTests() {
  group('Post reading surface', () {
    const phone = Size(390, 844);
    const english = Locale('en');
    final now = postFixtureCreatedAt.add(const Duration(hours: 1));
    final active = fixturePost().copyWith(
      expiresAt: now.add(const Duration(hours: 4)),
    );
    final root = find.byType(PostRootPinCard);
    final pill = find.byType(TenturaLifetimePill);
    final details = find.byType(PostInfoSheet);
    Finder inRoot(Finder matching) =>
        find.descendant(of: root, matching: matching);
    Finder inDetails(Finder matching) =>
        find.descendant(of: details, matching: matching);
    Finder messageList() => find.descendant(
      of: find.byType(BasicChatBody),
      matching: find.byType(ListView),
    );
    Finder peopleButton(String label) =>
        find.bySemanticsLabel(RegExp(RegExp.escape(label))).first;

    setUpAll(loadBundledBodyFont);
    setUp(() => RelativeTimestampTicker.debugClock = () => now);
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    for (final (locale, title, menu, ownerLabel) in [
      (english, 'Post', 'Post details', 'Your post'),
      (const Locale('ru'), 'Пост', 'О посте', 'Ваш пост'),
    ]) {
      testWidgets(
        '${locale.languageCode}: the first overflow action opens Post details',
        (tester) async {
          await pumpPostScreen(
            tester,
            beacon: active,
            viewer: postFixtureAuthor,
            locale: locale,
            surface: phone,
            clock: () => now,
          );
          await _openOverflow(tester);
          final firstItem = find.byType(PopupMenuItem<PostAction>).first;
          final firstLabel = find.descendant(
            of: firstItem,
            matching: find.text(menu),
          );
          expect(firstLabel, findsOneWidget);
          await tester.tap(firstLabel);
          await _settle(tester);
          expect(details, findsOneWidget);
        },
      );

      testWidgets(
        '${locale.languageCode}: the author sees the Post title and author label',
        (tester) async {
          await pumpPostScreen(
            tester,
            beacon: active,
            viewer: postFixtureAuthor,
            locale: locale,
            surface: phone,
            clock: () => now,
          );
          expect(_titleText(title), findsOneWidget);
          expect(
            _inAppBar(find.textContaining(postFixtureBody, findRichText: true)),
            findsNothing,
          );
          expect(inRoot(find.text(ownerLabel)), findsOneWidget);
        },
      );

      testWidgets(
        '${locale.languageCode}: a reader does not see the author-only label',
        (tester) async {
          await pumpPostScreen(
            tester,
            beacon: active,
            viewer: postFixtureReader,
            locale: locale,
            surface: phone,
            clock: () => now,
          );
          expect(root, findsOneWidget);
          expect(find.text(ownerLabel), findsNothing);
          expect(_titleText(title), findsOneWidget);
        },
      );
    }

    testWidgets('a muted, pinned Post keeps its title shortcut without '
        'the mute and pin glyphs in the bar', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: active,
        viewer: postFixtureReader,
        summary: PostSummary(
          id: postFixtureId,
          authorId: postFixtureAuthor.id,
          authorName: postFixtureAuthor.displayName,
          rootExcerpt: postFixtureBody,
          lastActivityAt: postFixtureCreatedAt,
          mutedForever: true,
          pinnedAt: postFixtureCreatedAt,
        ),
        locale: english,
        surface: phone,
        clock: () => now,
      );
      expect(_mutedIndicator(), findsNothing);
      expect(_inAppBar(find.byIcon(Icons.push_pin)), findsNothing);
      expect(_inAppBar(find.byIcon(Icons.push_pin_outlined)), findsNothing);
      final title = _inAppBar(find.text('Post'));
      expect(title, findsOneWidget);
      expect(inRoot(find.text('Your post')), findsNothing);
      await tester.tap(title);
      await _settle(tester);
      expect(details, findsOneWidget);
    });

    testWidgets('the room root is unframed, with a full-width divider '
        'before Replies', (tester) async {
      await pumpPostScreen(
        tester,
        beacon: active,
        viewer: postFixtureReader,
        messages: _longConversation(1),
        locale: english,
        surface: phone,
        clock: () => now,
      );
      await tester.pumpAndSettle();
      final room = find.byType(BeaconRoomBody);
      final roomRoot = find.descendant(of: room, matching: root);
      expect(roomRoot, findsOneWidget);
      final list = messageList();
      expect(list, findsOneWidget);
      expect(
        find.descendant(
          of: _roomHeader(roomRoot, list),
          matchRoot: true,
          matching: find.byWidgetPredicate((w) {
            if (w is! Material) return false;
            return switch (w.shape) {
              OutlinedBorder(:final side) => side.style != BorderStyle.none,
              final shape? => shape.dimensions != EdgeInsets.zero,
              null => false,
            };
          }),
        ),
        findsNothing,
        reason: 'Neither the root nor a wrapper in the chat header is framed.',
      );
      expect(tester.widget(roomRoot), hasPostRootPresentation('page'));
      final rootRect = tester.getRect(roomRoot);
      final replies = find.descendant(of: room, matching: find.text('Replies'));
      expect(replies, findsOneWidget);
      final repliesTop = tester.getTopLeft(replies).dy;
      final divider = find
          .descendant(
            of: room,
            matching: find.byType(Divider),
          )
          .evaluate()
          .map((element) => element.findRenderObject())
          .whereType<RenderBox>()
          .map((box) => box.localToGlobal(Offset.zero) & box.size)
          .where(
            (rect) => rect.top >= rootRect.bottom && rect.bottom <= repliesTop,
          );
      expect(divider, hasLength(1));
      final roomRect = tester.getRect(room);
      expect(divider.single.left, closeTo(roomRect.left, 0.1));
      expect(divider.single.right, closeTo(roomRect.right, 0.1));
    });

    for (final (label, remaining, warn) in [
      ('neutral at exactly three hours', const Duration(hours: 3), false),
      (
        'warns just below three hours',
        const Duration(hours: 2, minutes: 59),
        true,
      ),
      ('reads Archived after expiration', const Duration(minutes: -1), false),
    ]) {
      testWidgets('the single lifetime pill $label', (tester) async {
        await pumpPostScreen(
          tester,
          beacon: active.copyWith(expiresAt: now.add(remaining)),
          viewer: postFixtureReader,
          surface: phone,
          clock: () => now,
        );
        expect(pill, findsOneWidget);
        expect(inRoot(pill), findsOneWidget);
        final tokens = tester.element(pill).tt;
        final state = tester.widget<TenturaLifetimePill>(pill).state;
        expect(state.warn, warn);
        if (remaining.isNegative) {
          final copy = lookupL10n(const Locale('ru'));
          expect(
            find.descendant(
              of: pill,
              matching: find.text(copy.postArchivedMarker),
            ),
            findsOneWidget,
          );
        } else {
          expect(state.remaining, remaining);
          final glyph = find.descendant(
            of: pill,
            matching: find.byIcon(Icons.hourglass_empty),
          );
          expect(glyph, findsOneWidget);
          expect(
            tester.widget<Icon>(glyph).color,
            warn ? tokens.warn : tokens.textMuted,
          );
        }
      });
    }

    for (final (policy, label) in [
      (BeaconForwardPolicyValue.open, '6 people · Can be forwarded'),
      (BeaconForwardPolicyValue.closed, '6 people · Invite only'),
    ]) {
      testWidgets(
        'the people button says "$label" and opens details at People',
        (
          tester,
        ) async {
          await pumpPostScreen(
            tester,
            beacon: active.copyWith(forwardPolicy: policy),
            viewer: postFixtureReader,
            messages: [
              fixturePostRootMessage().copyWith(body: 'Bike ride?'),
              ..._longConversation(1).skip(1),
            ],
            // The room already includes the author. Do not count them again.
            participants: [
              roomBodyAdmittedParticipant(
                beaconId: postFixtureId,
                profile: postFixtureAuthor,
                role: BeaconParticipantRoleBits.author,
              ),
              for (final profile in [
                postFixtureReader,
                postFixtureOther,
                const Profile(id: 'Uann', displayName: 'Ann'),
                const Profile(id: 'Ujo', displayName: 'Jo'),
                const Profile(id: 'Ual', displayName: 'Al'),
              ])
                roomBodyAdmittedParticipant(
                  beaconId: postFixtureId,
                  profile: profile,
                ),
            ],
            locale: english,
            surface: phone,
            clock: () => now,
          );
          await tester.pumpAndSettle();
          expect(inRoot(find.text(label)), findsOneWidget);
          final row = peopleButton(label);
          expect(row, findsOneWidget);
          final node = tester.getSemantics(row);
          expect(node.flagsCollection.isButton, isTrue);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          final replies = RegExp(
            r'\b\d+ repl(?:y|ies)\b',
            caseSensitive: false,
          );
          expect(node.label, isNot(matches(replies)));
          expect(
            find.descendant(
              of: row,
              matching: find.textContaining(replies, findRichText: true),
            ),
            findsNothing,
          );
          final stack = inRoot(find.byType(TenturaAvatarStack));
          expect(stack, findsOneWidget);
          expect(
            find.descendant(of: stack, matching: find.byType(TenturaAvatar)),
            findsNWidgets(4),
            reason:
                'Six participants fill all four face slots without adding a fifth.',
          );
          final rowRect = tester.getRect(row);
          expect(rowRect.height, greaterThanOrEqualTo(48));
          final body = inRoot(find.text('Bike ride?', findRichText: true));
          expect(body, findsOneWidget);
          expect(
            rowRect.top - tester.getBottomLeft(body).dy,
            inInclusiveRange(0, 16),
          );
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(details, findsOneWidget);
          final people = inDetails(find.byType(PostParticipantsList));
          expect(people, findsOneWidget);
          expect(
            tester.getTopLeft(people).dy,
            inInclusiveRange(0, phone.height - 1),
          );
          final heading = find
              .descendant(
                of: people,
                matching: find.textContaining(
                  RegExp(r'^(?:People|Participants)\b'),
                ),
              )
              .first;
          expect(heading.hitTestable(), findsOneWidget);
        },
      );
    }

    for (final scale in [1.3, 2.0]) {
      testWidgets('Russian at 375×667 and $scale× shows the complete '
          'author name without overflow', (tester) async {
        const name = 'Александра Сергеевна Волкова';
        await pumpPostScreen(
          tester,
          beacon: active.copyWith(
            author: postFixtureAuthor.copyWith(displayName: name),
          ),
          viewer: postFixtureReader,
          surface: kPhoneSurface,
          textScale: scale,
          clock: () => now,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final author = inRoot(find.text(name));
        expect(author, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(author);
        expect(paragraph.overflow, isNot(TextOverflow.ellipsis));
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(pill, findsOneWidget);
        final nameRect = tester.getRect(author);
        final pillRect = tester.getRect(pill);
        if (pillRect.left < nameRect.right) {
          expect(pillRect.top, greaterThanOrEqualTo(nameRect.bottom));
        }
      });
    }

    testWidgets(
      'a tall phone opens a short Post expanded with its reply field',
      (
        tester,
      ) async {
        const body = 'Bike ride on Saturday?';
        await pumpPostScreen(
          tester,
          beacon: active,
          viewer: postFixtureReader,
          messages: [fixturePostRootMessage().copyWith(body: body)],
          locale: english,
          surface: phone,
          clock: () => now,
        );
        await tester.pumpAndSettle();
        final expanded = find.byKey(const Key('PostRootPinCard.expanded'));
        expect(expanded, findsOneWidget);
        expect(
          find.descendant(
            of: expanded,
            matching: find.text(body, findRichText: true),
          ),
          findsOneWidget,
        );
        final reply = find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.byType(TextField),
        );
        expect(reply.hitTestable(), findsOneWidget);
        final bounds = tester.getRect(reply);
        expect(bounds.top, greaterThanOrEqualTo(0));
        expect(bounds.bottom, lessThanOrEqualTo(phone.height));
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(phone.width));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('scroll past 12 pixels collapses the root to one line; '
        'tapping restores the full root', (tester) async {
      const text =
          'Join us for a Saturday morning ride along the river '
          'before we stop for lunch together in the park.';
      await pumpPostScreen(
        tester,
        beacon: active,
        viewer: postFixtureReader,
        summary: fixturePostSummary(rootExcerpt: text),
        messages: [
          fixturePostRootMessage().copyWith(body: text),
          ..._longConversation(40).skip(1),
        ],
        locale: english,
        surface: phone,
        clock: () => now,
      );
      await tester.pumpAndSettle();
      final list = messageList();
      final controller = tester.widget<ListView>(list).controller!;
      controller.jumpTo(12);
      await tester.pumpAndSettle();
      final expanded = find.byKey(const Key('PostRootPinCard.expanded'));
      expect(expanded, findsOneWidget);
      final drag = await tester.startGesture(tester.getCenter(list));
      // Win the vertical drag arena before measuring the 20 px of scroll.
      for (var step = 0; step < 2; step++) {
        await drag.moveBy(const Offset(0, -20));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(12));
      final strip = find.byKey(const Key('PostRootPinCard.collapsed'));
      expect(strip, findsOneWidget);
      final excerpt = find.descendant(of: strip, matching: find.text(text));
      expect(excerpt, findsOneWidget);
      expect(tester.widget<Text>(excerpt).maxLines, 1);
      final paragraph = tester.renderObject<RenderParagraph>(excerpt);
      final lines = TextPainter(
        text: paragraph.text,
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      addTearDown(lines.dispose);
      expect(
        tester.getSize(excerpt).height,
        lessThan(2 * lines.preferredLineHeight),
      );
      await tester.tap(strip);
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(0, 0.1));
      expect(strip, findsNothing);
      expect(
        find.descendant(
          of: expanded,
          matching: find.text(text, findRichText: true),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'the lifetime fact in details uses the pill hourglass, not a clock',
      (
        tester,
      ) async {
        await pumpPostScreen(
          tester,
          beacon: active,
          viewer: postFixtureReader,
          surface: phone,
          clock: () => now,
        );
        await _openInfo(tester);
        expect(inDetails(find.byIcon(Icons.schedule)), findsNothing);
        final hourglass = find.descendant(
          of: pill,
          matching: find.byIcon(Icons.hourglass_empty),
        );
        expect(hourglass, findsOneWidget);
        expect(
          inDetails(find.byIcon(tester.widget<Icon>(hourglass).icon!)),
          findsOneWidget,
        );
      },
    );

    for (final surface in [phone, const Size(1440, 900)]) {
      for (final brightness in Brightness.values) {
        testWidgets('${surface.width.toInt()}×${surface.height.toInt()} '
            '${brightness.name}: the Post, lifetime and people fit', (
          tester,
        ) async {
          await pumpPostScreen(
            tester,
            beacon: active,
            viewer: postFixtureReader,
            locale: english,
            surface: surface,
            brightness: brightness,
            clock: () => now,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(_inAppBar(find.text('Post')), findsOneWidget);
          expect(pill, findsOneWidget);
          expect(
            inRoot(find.text('2 people · Can be forwarded')),
            findsOneWidget,
          );
        });
      }
    }
  });
}
