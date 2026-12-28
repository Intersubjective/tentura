import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/room_message_bubble_shape.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_view/beacon_view_screen_harness.dart';
import '../post_view/post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import '../post_view/support/post_replies_header_finders.dart';
import 'room_cubit_fakes.dart';
import 'support/chat_surface_finders.dart';
import 'support/room_body_harness.dart';
import 'support/room_hint_wire_harness.dart';

const _opening = 'Ladder for Saturday';
const _reply = 'Ответ: лестница будет в субботу';
const _replyId = 'Mchatreply01';
const _annId = 'Uchatpeer01';
const _ownReplyId = 'Mchatreply02';
const _ownReply = 'Спасибо, договорились';
const _viewer = Profile(id: roomHintWireViewerId, displayName: 'Maria');

Finder _renderedReply(Finder tile, String text) => find.descendant(
  of: tile,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text.toPlainText(includePlaceholders: false) == text,
    description: 'reply paragraph "$text"',
  ),
);

Map<String, dynamic> _wireRow({
  required String beaconId,
  required String id,
  required String body,
  required DateTime at,
  String author = _annId,
}) => {
  ...roomHintWireMessageRow(
    id: id,
    authorId: author,
    authorTitle: author == _annId ? 'Ann' : 'Maria',
    body: body,
    createdAt: at.toUtc().toIso8601String(),
  ),
  'beaconId': beaconId,
};

Future<void> _pumpRequest(
  WidgetTester tester, {
  required FakeBeaconThreadsRepository repository,
  required Size size,
  required Brightness brightness,
  required Locale locale,
  required TextScaler textScaler,
}) async {
  final effects = FakeUiEffectPort();
  final host = ThreadHostCubit(
    beaconId: kRoomCubitFakeBeaconId,
    roomCubitFactory:
        ({
          required beaconId,
          threadItemId,
          initialUnreadAnchorAt,
          capabilities = const RoomCapabilities.request(),
        }) => RoomCubit(
          beaconId: beaconId,
          threadItemId: threadItemId,
          initialUnreadAnchorAt: initialUnreadAnchorAt,
          capabilities: capabilities,
          beaconRoomCase: roomCubitMakeCase(repository),
          coordinationItemRoomSync: CoordinationItemRoomSync(),
          presenceRepository: roomCubitFakePresenceRepository(),
          effects: effects,
        ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final closing = host.close();
    await tester.pump();
    await closing;
  });
  await pumpBeaconViewHarness(
    tester,
    size: size,
    brightness: brightness,
    locale: locale,
    textScaler: textScaler,
    viewTab: kBeaconViewTabThreads,
    beaconState: beaconViewHarnessAuthorState(
      beaconId: kRoomCubitFakeBeaconId,
      authorId: roomHintWireViewerId,
    ),
    threadsState: beaconViewHarnessThreadsState(authorId: roomHintWireViewerId),
    host: host,
    roomRepo: repository,
    uiEffects: effects,
    appBuilder: (_, child) => BlocProvider<PresenceCubit>.value(
      value: RoomBodyHarnessPresenceCubit(),
      child: child,
    ),
  );
}

void main() {
  final layouts = [
    for (final size in const [Size(390, 844), Size(1440, 900)])
      for (final brightness in Brightness.values)
        (
          size: size,
          brightness: brightness,
          locale: const Locale('en'),
          textScaler: TextScaler.noScaling,
        ),
    for (final brightness in Brightness.values)
      (
        size: kPhoneSurface,
        brightness: brightness,
        locale: const Locale('ru'),
        textScaler: const TextScaler.linear(1.3),
      ),
  ];
  for (final post in [false, true]) {
    final surface = post ? 'Post replies' : 'Request Discussion';
    for (final (:size, :brightness, :locale, :textScaler) in layouts) {
      testWidgets(
        '$surface renders the shared chat at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name}/${locale.languageCode}',
        (
          tester,
        ) async {
          final beaconId = post ? postChatHarnessId : kRoomCubitFakeBeaconId;
          final server = RoomHintWireServer()
            ..messageRows = [
              if (post)
                _wireRow(
                  beaconId: beaconId,
                  id: postChatHarnessRootId,
                  body: _opening,
                  at: DateTime(2026, 11, 13, 9),
                  author: _viewer.id,
                ),
              _wireRow(
                beaconId: beaconId,
                id: _replyId,
                body: _reply,
                at: DateTime(2026, 11, 13, 10),
              ),
              _wireRow(
                beaconId: beaconId,
                id: _ownReplyId,
                body: _ownReply,
                at: DateTime(2026, 11, 13, 10, 2),
                author: _viewer.id,
              ),
            ];
          final wire = (await tester.runAsync(
            () => RoomHintWire.start(server),
          ))!;
          final repository = RoomOverRealHintWireRepository(wire.repository);
          addTearDown(() => tester.runAsync(wire.close));
          addTearDown(repository.dispose);
          addTearDown(GetIt.I.reset);
          if (locale.languageCode == 'ru') await usePhoneSurface(tester);

          if (post) {
            await pumpPostChatScreen(
              tester,
              facts: FakeBeaconFactCardRepository(),
              roomRepository: repository,
              viewer: _viewer,
              size: size,
              brightness: brightness,
              locale: locale,
              textScaler: textScaler,
            );
          } else {
            await _pumpRequest(
              tester,
              repository: repository,
              size: size,
              brightness: brightness,
              locale: locale,
              textScaler: textScaler,
            );
          }
          final view = post
              ? find.byType(PostViewScreen)
              : find.byType(BeaconViewScreen);
          final tile = find.descendant(
            of: view,
            matching: messageTile(_replyId),
          );
          final ownTile = find.descendant(
            of: view,
            matching: messageTile(_ownReplyId),
          );
          final reply = _renderedReply(tile, _reply).hitTestable();
          final ownReply = _renderedReply(ownTile, _ownReply).hitTestable();
          for (
            var i = 0;
            i < 40 && (reply.evaluate().isEmpty || ownReply.evaluate().isEmpty);
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(server.queried, contains('RoomMessageList'));
          expect(view, findsOneWidget);
          expect(reply, findsOneWidget);
          expect(ownReply, findsOneWidget);
          expect(
            find.descendant(of: view, matching: find.byType(RoomDateSeparator)),
            findsOneWidget,
          );
          final bubble = messageBubble(_replyId);
          final context = tester.element(bubble);
          expect(
            MediaQuery.textScalerOf(context).scale(10),
            textScaler.scale(10),
          );
          expect(Localizations.localeOf(context), locale);
          expect(MediaQuery.sizeOf(context), size);
          final theme = Theme.of(context);
          expect(theme.brightness, brightness);
          final ownBubble = messageBubble(_ownReplyId);
          expect(
            tester.getRect(ownBubble).center.dx,
            greaterThan(tester.getRect(bubble).center.dx),
            reason: 'the signed-in viewer’s reply is trailing',
          );
          expect(
            tester.widget<Material>(ownBubble).color,
            theme.colorScheme.primaryContainer,
          );
          expect(
            tester.widget<RichText>(ownReply).text.style?.color,
            theme.colorScheme.onPrimaryContainer,
            reason: 'the wire-backed outgoing reply uses the brand foreground',
          );
          final material = tester.widget<Material>(bubble);
          expect(
            (material.shape! as RoomMessageBubbleShape).side,
            BorderSide.none,
            reason:
                'wire replies on both screens use the borderless incoming bubble',
          );
          // The bubble lies on the chat background, also where a wide window
          // puts the chat in a card.
          expect(material.color, context.tt.card);
          expect(
            find.ancestor(
              of: bubble,
              matching: find.byType(TenturaChatBackground),
            ),
            findsOneWidget,
          );
          expect(
            find.ancestor(
              of: bubble,
              matching: find.byType(TenturaChatOnCard),
            ),
            size.width > 1000 ? findsOneWidget : findsNothing,
          );
          if (post) {
            final day = find.descendant(
              of: view,
              matching: find.byType(RoomDateSeparator),
            );
            expectBorderlessPostDatePill(tester, day);

            // The chat opens near the unread replies. On a short viewport
            // the list heading may only be in view at the start of the list.
            final scrollable = Scrollable.of(tester.element(bubble));
            scrollable.position.jumpTo(scrollable.position.minScrollExtent);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expectPostRepliesHeader(
              tester,
              title: locale.languageCode == 'ru' ? 'Ответы' : 'Replies',
              replyCount: 2,
            );
          }
        },
      );
    }
  }
}
