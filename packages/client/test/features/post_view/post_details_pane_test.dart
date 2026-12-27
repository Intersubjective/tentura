import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/favorites/data/repository/favorites_remote_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/post_view/data/repository/post_mute_repository.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../beacon_threads/fact_origin_test_support.dart' show copiedFact;
import '../constellation/fixtures/constellation_reference_fixture.dart';
import 'support/post_screen_harness.dart';

const _desktop = Size(1440, 900);
const _phone = Size(390, 844);
const _dialogSize = Size(900, 900);

Finder get _pane => find.byKey(TenturaSupportingPaneLayout.supportingKey);
Finder get _primary => find.byKey(TenturaSupportingPaneLayout.primaryKey);
Finder get _details => find.byType(PostDetailsContent);
Finder _inside(Finder host, Finder child) =>
    find.descendant(of: host, matching: child);
Finder _paneText(String label) =>
    _inside(_pane, find.text(label, findRichText: true));

// RichText includes both plain Text and standalone spans. Check icon-only
// actions and labelled controls too, without counting layout padding.
bool _isPaneContent(Widget widget) {
  if (widget is Semantics) {
    final properties = widget.properties;
    return properties.header == true ||
        properties.button == true ||
        properties.label?.isNotEmpty == true;
  }
  return widget is RichText || widget is Icon || widget is Image;
}

Future<void> _scrollRussianDetails(WidgetTester tester) async {
  final about = tester.element(_inside(_details, find.text('Об этом посте')));
  expect(MediaQuery.textScalerOf(about).scale(10), 13);
  final scrollable = Scrollable.of(about);
  final unseen = {'Переслать', 'Факты', 'Люди', 'Удалить пост'};
  // Overlap successive viewports and check each layout, not just the end.
  for (var step = 0; step < 20; step++) {
    expect(tester.takeException(), isNull);
    unseen.removeWhere(
      (label) => _inside(
        _details,
        find.text(label),
      ).hitTestable().evaluate().isNotEmpty,
    );
    if (scrollable.position.extentAfter == 0) break;
    await tester.timedDrag(
      find.byWidget(scrollable.widget),
      Offset(0, -scrollable.position.viewportDimension / 3),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
  }
  expect(tester.takeException(), isNull);
  expect(scrollable.position.extentAfter, 0);
  expect(unseen, isEmpty, reason: 'Each section must come into view');
  expect(
    _inside(_details, find.text('Удалить пост')).hitTestable(),
    findsOneWidget,
  );
}

void _expectInlineDetails() {
  expect(_pane, findsOneWidget);
  expect(_inside(_pane, _details), findsOneWidget);
  expect(_details, findsOneWidget);
  expect(find.byType(Dialog), findsNothing);
  expect(find.byType(BottomSheet), findsNothing);
}

/// Count pushes only after the popup itself has opened. Selecting a command
/// may dismiss that popup, but a pane toggle must not navigate anywhere.
Future<int> _selectDetails(
  WidgetTester tester,
  PostScreenHarness screen, {
  String label = 'Post details',
}) async {
  await tester.tap(_inside(find.byType(AppBar), find.byIcon(Icons.more_vert)));
  await tester.pumpAndSettle();
  final before = screen.navigations;
  final item = find.text(label).hitTestable();
  expect(item, findsOneWidget);
  await tester.tap(item);
  await tester.pumpAndSettle();
  return screen.navigations - before;
}

/// A write changes the conversation row returned by the next real cubit
/// refresh. The tests never emit a pinned or muted UI state themselves.
class _Conversation extends Fake
    implements
        PostsRepositoryPort,
        FavoritesRemoteRepository,
        PostMuteRepository {
  final pins = <String>[];
  final mutes = <({String id, DateTime? until})>[];

  @override
  Future<void> pin(Beacon beacon) async => pins.add(beacon.id);

  @override
  Future<void> setMute({required String beaconId, DateTime? mutedUntil}) async {
    mutes.add((id: beaconId, until: mutedUntil));
  }

  @override
  Future<PostSummary?> postSummary(String id) async => PostSummary(
    id: id,
    authorId: postFixtureAuthor.id,
    authorName: postFixtureAuthor.displayName,
    lastActivityAt: postFixtureCreatedAt,
    rootExcerpt: postFixtureBody,
    pinnedAt: pins.contains(id) ? postFixtureCreatedAt : null,
    mutedUntil: mutes.where((m) => m.id == id).lastOrNull?.until,
  );
}

Future<PostScreenHarness> _openDesktop(
  WidgetTester tester, {
  _Conversation? conversation,
  DateTime Function()? clock,
}) async {
  final screen = await pumpPostScreen(
    tester,
    beacon: fixturePost(viewerCanForward: true),
    viewer: postFixtureReader,
    locale: const Locale('en'),
    surface: _desktop,
    postsRepository: conversation,
    clock: clock,
  );
  if (conversation != null) {
    screen.cubit
      ..favoritesRepository = conversation
      ..muteRepository = conversation;
  }
  await tester.pumpAndSettle();
  return screen;
}

void main() {
  group('Post details beside the conversation', () {
    for (final brightness in Brightness.values) {
      testWidgets(
        '1440×900 opens the fetched Post beside a 360-wide details pane '
        'without a tap (${brightness.name})',
        (tester) async {
          const author = 'Cycling group organizer';
          final sent = <WireSent>[];
          await tester.runAsync(() async {
            await withRemoteWire(
              {
                'BeaconFetchById': {
                  '__typename': 'query_root',
                  'beacon_by_pk': readablePostWire(author),
                  'blocked_request_author': <Object>[],
                },
              },
              sent,
              (remote) async {
                final realtime = TestRealtimeSyncPort();
                final repository = BeaconRepository(remote, realtime);
                addTearDown(realtime.dispose);
                addTearDown(repository.dispose);
                await pumpPostScreen(
                  tester,
                  beacon: fixturePost(),
                  viewer: postFixtureReader,
                  wireRepository: repository,
                  surface: _desktop,
                  brightness: brightness,
                  locale: const Locale('en'),
                );
                await tester.pumpAndSettle();
                expect(sent.map((call) => call.variables['id']), [
                  postFixtureId,
                ]);
                final root = find.byType(PostRootPinCard);
                expect(_inside(root, find.text(author)), findsOneWidget);
                _expectInlineDetails();
                expect(_inside(_primary, root), findsOneWidget);
                final primary = tester.getRect(_primary);
                final pane = tester.getRect(_pane);
                expect(primary.width, closeTo(636, 0.5));
                // The same chat pane as a wide Request, the Post on it.
                expect(
                  tester.getRect(find.byType(BeaconChatPane)),
                  primary,
                );
                expect(pane.left - primary.right, closeTo(12, 0.5));
                final post = tester.widget<DecoratedBox>(
                  _inside(root, find.byType(DecoratedBox)).first,
                );
                expect(
                  (post.decoration as BoxDecoration).color,
                  tester.element(root).tt.card,
                );
                expect(primary.right, lessThanOrEqualTo(pane.left));
                expect(pane.width, 360);
                expect(
                  _paneText('About this post').hitTestable(),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
              },
            ).timeout(const Duration(seconds: 15));
          });
        },
      );
    }

    testWidgets(
      'About comes first, without modal chrome, above the four actions',
      (
        tester,
      ) async {
        await _openDesktop(tester);
        _expectInlineDetails();
        expect(_inside(_pane, find.byType(TenturaSheetHeader)), findsNothing);
        expect(_paneText('Post details'), findsNothing);
        expect(_inside(_pane, find.byType(TenturaDismissButton)), findsNothing);
        expect(_paneText('Close'), findsNothing);
        expect(_inside(_pane, find.byTooltip('Close')), findsNothing);
        final about = _paneText('About this post');
        expect(about.hitTestable(), findsOneWidget);
        final top = tester.getTopLeft(about).dy;
        final content = _inside(_pane, find.byWidgetPredicate(_isPaneContent));
        for (final item in content.evaluate()) {
          expect(
            tester.getTopLeft(find.byElementPredicate((e) => e == item)).dy,
            greaterThanOrEqualTo(top),
            reason: '${item.widget} precedes About',
          );
        }
        for (final label in ['Forward', 'Mute', 'Pin', 'On field']) {
          expect(_paneText(label).hitTestable(), findsOneWidget);
          expect(tester.getTopLeft(_paneText(label)).dy, greaterThan(top));
        }
      },
    );

    testWidgets('Pin saves this Post and changes to Unpin in the open pane', (
      tester,
    ) async {
      final conversation = _Conversation();
      final screen = await _openDesktop(tester, conversation: conversation);
      final before = screen.navigations;
      final pin = _paneText('Pin').hitTestable();
      expect(pin, findsOneWidget);
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(conversation.pins, [postFixtureId]);
      expect(screen.screenPops, 0);
      expect(screen.navigations, before);
      _expectInlineDetails();
      expect(_paneText('Unpin').hitTestable(), findsOneWidget);
      expect(_paneText('Pin'), findsNothing);
    });

    testWidgets(
      'Mute applies the chosen three hours and dismisses only the picker',
      (
        tester,
      ) async {
        final now = DateTime.now().toUtc();
        final conversation = _Conversation();
        final screen = await _openDesktop(
          tester,
          conversation: conversation,
          clock: () => now,
        );
        GetIt.I.registerSingleton(
          constellationCaseForField(constellationReferenceField()),
        );
        final before = screen.navigations;
        final mute = _paneText('Mute').hitTestable();
        expect(mute, findsOneWidget);
        await tester.tap(mute);
        await tester.pumpAndSettle();
        final picker = find.byType(SimpleDialog);
        expect(picker, findsOneWidget);
        expect(conversation.mutes, isEmpty);
        await tester.tap(_inside(picker, find.text('For 3 hours')));
        await tester.pumpAndSettle();
        expect(conversation.mutes, [
          (id: postFixtureId, until: now.add(const Duration(hours: 3))),
        ]);
        expect(picker, findsNothing);
        expect(screen.screenPops, 0);
        expect(screen.navigations, before + 1);
        _expectInlineDetails();
        expect(_paneText('Unmute').hitTestable(), findsOneWidget);
      },
    );

    testWidgets(
      'Post details in overflow hides and restores the pane in place',
      (
        tester,
      ) async {
        final screen = await _openDesktop(tester);
        _expectInlineDetails();
        expect(await _selectDetails(tester, screen), 0);
        expect(_pane, findsNothing);
        expect(_details, findsNothing);
        expect(find.byType(Dialog), findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(PostRootPinCard), findsOneWidget);
        // The chat keeps its card, now alone in the middle of the page.
        final chat = tester.getRect(find.byType(BeaconChatPane));
        expect(chat.width, closeTo(600, 0.5));
        expect(
          chat.center.dx,
          closeTo(tester.getCenter(find.byType(AppBar)).dx, 0.5),
        );
        expect(await _selectDetails(tester, screen), 0);
        _expectInlineDetails();
        expect(_paneText('About this post').hitTestable(), findsOneWidget);
        expect(screen.screenPops, 0);
      },
    );

    testWidgets(
      'the root people row shows People in place even with many Facts',
      (
        tester,
      ) async {
        final screen = await _openDesktop(tester);
        screen.room.emitHarnessState(
          screen.room.state.copyWith(
            factCards: [
              for (var i = 0; i < 12; i++)
                copiedFact(
                  id: 'Fpostroute$i',
                  beaconId: postFixtureId,
                  originBeaconKind: null,
                  factText:
                      'Route stop $i: bring lights and a spare inner tube.',
                ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        final row = _inside(
          find.byType(PostRootPinCard),
          find.text('2 people · Can be forwarded'),
        );
        expect(row.hitTestable(), findsOneWidget);
        final people = _inside(
          _pane,
          find.byKey(PostInfoSheet.participantsKey),
        );
        _expectInlineDetails();
        final before = screen.navigations;
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(screen.navigations, before);
        expect(screen.screenPops, 0);
        _expectInlineDetails();
        expect(people, findsOneWidget);
        final viewport = tester.getRect(_pane);
        final section = tester.getRect(people);
        expect(viewport.intersect(section), section);
        expect(
          _inside(people, find.text('People')).hitTestable(),
          findsOneWidget,
        );
      },
    );
  });

  group('Post details shared by modal and pane hosts', () {
    for (final (size, brightness, russian) in [
      (_dialogSize, Brightness.light, false),
      for (final mode in Brightness.values) (_phone, mode, false),
      (kPhoneSurface, Brightness.light, true),
    ]) {
      final dialog = size == _dialogSize;
      final host = dialog ? Dialog : BottomSheet;
      testWidgets(
        '${size.width.toInt()}×${size.height.toInt()} ${brightness.name} '
        '${russian ? 'RU 1.3× ' : ''}overflow opens a $host with the same '
        'details and actions as a fresh desktop Post',
        (tester) async {
          Future<PostScreenHarness> openPost(Size surface) => pumpPostScreen(
            tester,
            beacon: fixturePost(viewerCanForward: true),
            viewer: postFixtureAuthor,
            locale: Locale(russian ? 'ru' : 'en'),
            surface: surface,
            textScale: russian ? 1.3 : 1,
            brightness: brightness,
          );
          final actions = russian
              ? ['Переслать', 'Заглушить', 'Закрепить', 'На поле']
              : ['Forward', 'Mute', 'Pin', 'On field'];
          void expectSharedContent(Finder host) {
            final content = _inside(host, _details);
            expect(content, findsOneWidget);
            for (final action in actions) {
              expect(
                _inside(content, find.text(action, findRichText: true)),
                findsOneWidget,
              );
            }
          }

          final screen = await openPost(size);
          await tester.pumpAndSettle();
          expect(_pane, findsNothing);
          expect(_details, findsNothing);
          final title = russian ? 'О посте' : 'Post details';
          final about = russian ? 'Об этом посте' : 'About this post';
          expect(await _selectDetails(tester, screen, label: title), 1);
          final modal = find.byType(host);
          expectSharedContent(modal);
          expect(
            _inside(modal, find.text(title)).hitTestable(),
            findsOneWidget,
          );
          expect(
            _inside(_details, find.text(about)).hitTestable(),
            findsOneWidget,
          );
          expect(_pane, findsNothing);
          if (russian) await _scrollRussianDetails(tester);
          expect(tester.takeException(), isNull);

          // Compare independent launches, not a breakpoint transition.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await openPost(_desktop);
          await tester.pumpAndSettle();
          _expectInlineDetails();
          expectSharedContent(_pane);
          expect(_paneText(about).hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
