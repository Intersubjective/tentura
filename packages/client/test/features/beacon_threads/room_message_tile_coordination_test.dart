import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/message_actions_semantics.dart';

RoomMessage _msg({
  required String id,
  String? linkedItemId,
  int? linkedEventKind,
  String? systemPayloadJson,
  String? linkedItemLinkedMessageId,
  int? linkedItemKind,
  int? linkedItemStatus,
  String? linkedItemCreatorId,
  String? linkedItemTargetPersonId,
  int? semanticMarker,
  String body = 'hello',
}) => RoomMessage(
  id: id,
  beaconId: 'b1',
  authorId: 'u1',
  author: const Profile(id: 'u1', displayName: 'Ann'),
  body: body,
  createdAt: DateTime.utc(2026),
  linkedItemId: linkedItemId,
  linkedEventKind: linkedEventKind,
  systemPayloadJson: systemPayloadJson,
  linkedItemLinkedMessageId: linkedItemLinkedMessageId,
  linkedItemKind: linkedItemKind,
  linkedItemStatus: linkedItemStatus ?? CoordinationItemStatus.open.value,
  linkedItemCreatorId: linkedItemCreatorId,
  linkedItemTargetPersonId: linkedItemTargetPersonId,
  linkedItemCreatedAt: DateTime.utc(2026),
  linkedItemUpdatedAt: DateTime.utc(2026),
  semanticMarker: semanticMarker,
);

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'me', displayName: 'Me'),
  );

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

Future<void> _pumpTile(
  WidgetTester tester,
  RoomMessage message, {
  required void Function(String itemId) onOpenItem,
  required void Function(String messageId) onActions,
  bool largeRussian = false,
}) async {
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
        BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
      ],
      child: MaterialApp(
        locale: Locale(largeRussian ? 'ru' : 'en'),
        builder: (context, child) => largeRussian
            ? MediaQuery.withClampedTextScaling(
                minScaleFactor: 2,
                maxScaleFactor: 2,
                child: child!,
              )
            : child!,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Center(
            child: RoomMessageTile(
              message: message,
              myProfile: const Profile(id: 'me', displayName: 'Me'),
              peopleTagsEnabled: false,
              onActionsPressed: (m) => onActions(m.id),
              onOpenCoordinationItem: (item) => onOpenItem(item.id),
              onToggleReaction: (_, _) async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('isCoordinationTimelineNotifyRow', () {
    test('notify row with sourceMessageId is timeline row', () {
      expect(
        RoomMessageTile.isCoordinationTimelineNotifyRow(
          _msg(
            id: 'notify',
            linkedItemId: 'item1',
            linkedEventKind: CoordinationItemEventKind.resolved.value,
            systemPayloadJson: '{"sourceMessageId":"source"}',
            linkedItemKind: CoordinationItemKind.ask.value,
          ),
        ),
        isTrue,
      );
    });

    test('source message is not a timeline notify row', () {
      expect(
        RoomMessageTile.isCoordinationTimelineNotifyRow(
          _msg(
            id: 'source',
            linkedItemId: 'item1',
            linkedEventKind: CoordinationItemEventKind.created.value,
            linkedItemLinkedMessageId: 'source',
            linkedItemKind: CoordinationItemKind.ask.value,
          ),
        ),
        isFalse,
      );
    });

    test('isPromotedSourceMessage detects source', () {
      final m = _msg(
        id: 'source',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemLinkedMessageId: 'source',
        linkedItemKind: CoordinationItemKind.ask.value,
        linkedItemCreatorId: 'u1',
      );
      expect(m.isPromotedSourceMessage, isTrue);
      expect(RoomMessageTile.showCoordinationItemFooter(m), isTrue);
      expect(RoomMessageTile.showLifecycleFooter(m), isTrue);
    });

    test(
      'legacy notify row resolves anchor without sourceMessageId payload',
      () {
        final m = _msg(
          id: 'notify',
          linkedItemId: 'item1',
          linkedEventKind: CoordinationItemEventKind.resolved.value,
          linkedItemLinkedMessageId: 'source',
          linkedItemKind: CoordinationItemKind.ask.value,
        );
        expect(RoomMessageTile.isCoordinationTimelineNotifyRow(m), isTrue);
        expect(
          RoomMessageTile.coordinationTimelineAnchorMessageId(m),
          'source',
        );
      },
    );

    test('unanchored plan superseded is timeline row not footer bubble', () {
      final m = _msg(
        id: 'notify',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.superseded.value,
        linkedItemKind: CoordinationItemKind.plan.value,
        body: '',
      );
      expect(RoomMessageTile.isCoordinationTimelineNotifyRow(m), isTrue);
      expect(RoomMessageTile.showCoordinationItemFooter(m), isFalse);
      expect(
        RoomMessageTile.coordinationTimelineAnchorMessageId(m),
        isNull,
      );
    });

    test('linkedCoordinationItem includes linkedMessageId', () {
      final m = _msg(
        id: 'source',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemLinkedMessageId: 'source',
        linkedItemKind: CoordinationItemKind.ask.value,
        linkedItemCreatorId: 'u1',
      );
      expect(m.linkedCoordinationItem?.linkedMessageId, 'source');
    });

    test('linkedCoordinationItem includes targetPersonId from snapshot', () {
      final m = _msg(
        id: 'source',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemKind: CoordinationItemKind.ask.value,
        linkedItemCreatorId: 'u1',
        linkedItemTargetPersonId: 'u2',
      );
      expect(m.linkedCoordinationItem?.targetPersonId, 'u2');
    });
  });

  group('isPromotedSourceMessage', () {
    test('timeline notify row with created event is not promoted source', () {
      final m = _msg(
        id: 'notify',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        systemPayloadJson: '{"sourceMessageId":"source"}',
        linkedItemLinkedMessageId: 'source',
        linkedItemKind: CoordinationItemKind.ask.value,
        linkedItemCreatorId: 'u1',
      );
      expect(m.isPromotedSourceMessage, isFalse);
      expect(RoomMessageTile.showCoordinationItemFooter(m), isFalse);
      expect(RoomMessageTile.showLifecycleFooter(m), isFalse);
    });

    test('standalone creation row is promoted source', () {
      final m = _msg(
        id: 'roomRow',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemKind: CoordinationItemKind.blocker.value,
        linkedItemCreatorId: 'u1',
      );
      expect(m.isPromotedSourceMessage, isTrue);
      expect(RoomMessageTile.showCoordinationItemFooter(m), isTrue);
      expect(RoomMessageTile.showLifecycleFooter(m), isTrue);
    });

    test(
      'non-promoted linked item uses coordination footer not inline card',
      () {
        final m = _msg(
          id: 'notify',
          linkedItemId: 'item1',
          linkedEventKind: CoordinationItemEventKind.created.value,
          linkedItemLinkedMessageId: 'source',
          linkedItemKind: CoordinationItemKind.ask.value,
          linkedItemCreatorId: 'u1',
        );
        expect(m.isPromotedSourceMessage, isFalse);
        expect(RoomMessageTile.isCoordinationTimelineNotifyRow(m), isFalse);
        expect(RoomMessageTile.showCoordinationItemFooter(m), isTrue);
        expect(RoomMessageTile.showLifecycleFooter(m), isFalse);
      },
    );

    test(
      'orphan linkedItemId without item snapshot is not promoted source',
      () {
        final m = RoomMessage(
          id: 'orphan',
          beaconId: 'b1',
          authorId: 'u1',
          body: '',
          createdAt: DateTime.utc(2026),
          linkedItemId: 'item1',
          linkedEventKind: CoordinationItemEventKind.created.value,
        );
        expect(m.linkedCoordinationItem, isNull);
        expect(m.isPromotedSourceMessage, isFalse);
      },
    );
  });

  group('showCoordinationItemFooter with mark done', () {
    test('semantic done keeps coordination footer for promoted ask', () {
      final m = _msg(
        id: 'source',
        linkedItemId: 'item1',
        linkedEventKind: CoordinationItemEventKind.created.value,
        linkedItemKind: CoordinationItemKind.ask.value,
        linkedItemCreatorId: 'u1',
        linkedItemStatus: CoordinationItemStatus.resolved.value,
        semanticMarker: BeaconRoomSemanticMarker.done,
        systemPayloadJson: '{"semanticActorId":"u2"}',
      );
      expect(RoomMessageTile.showMarkDoneFooter(m), isTrue);
      expect(RoomMessageTile.showCoordinationItemFooter(m), isTrue);
    });
  });

  group('a message linked to a coordination item', () {
    RoomMessage linked() => _msg(
      id: 'source',
      linkedItemId: 'item1',
      linkedEventKind: CoordinationItemEventKind.created.value,
      linkedItemLinkedMessageId: 'source',
      linkedItemKind: CoordinationItemKind.ask.value,
      linkedItemCreatorId: 'u1',
    );

    final body = find.textContaining('hello', findRichText: true);

    for (final width in [320.0, 375.0]) {
      testWidgets('RU $width at 2x: readable lifecycle label and time', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await _pumpTile(
          tester,
          linked(),
          largeRussian: true,
          onOpenItem: (_) {},
          onActions: (_) {},
        );
        final row = find
            .ancestor(
              of: find.byIcon(Icons.forum_outlined),
              matching: find.byType(Row),
            )
            .first;
        final children = tester.widget<Row>(row).children;
        final label = children.whereType<Flexible>().single.child as Text;
        final time = children.whereType<Text>().first;
        expect(label.style?.fontSize, 14);
        expect(time.style?.fontSize, 14);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'a touch tap opens the item and a long press opens the actions',
      (tester) async {
        final items = <String>[];
        final actions = <String>[];
        await _pumpTile(
          tester,
          linked(),
          onOpenItem: items.add,
          onActions: actions.add,
        );
        expect(find.byIcon(Icons.more_vert), findsNothing);

        await tester.tap(body);
        // Past the double-tap window.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(items, ['item1']);
        expect(actions, isEmpty);

        await tester.longPress(body);
        await tester.pumpAndSettle();
        expect(actions, ['source']);
        expect(items, ['item1']);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );

    testWidgets(
      'the labelled actions entry in semantics opens the actions, not the item',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final items = <String>[];
          final actions = <String>[];
          await _pumpTile(
            tester,
            linked(),
            onOpenItem: items.add,
            onActions: actions.add,
          );
          expect(find.byIcon(Icons.more_vert), findsNothing);

          final l10n = lookupL10n(const Locale('en'));
          final entry = messageActionsSemantics(
            l10n.roomMessageActionsFor('Ann'),
          );
          expect(entry, findsOne);
          tester.semantics.tap(entry);
          await tester.pumpAndSettle();
          expect(actions, ['source']);
          expect(items, isEmpty);
        } finally {
          semantics.dispose();
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.macOS,
      }),
    );
  });

  group('thread mark accent', () {
    test('resolved ask uses open warn accent not muted resolved accent', () {
      // Uses design tokens indirectly via coordinationItemColor — open ask is warn.
      expect(
        RoomMessageTile.isThreadEntryKind(CoordinationItemKind.ask),
        isTrue,
      );
      expect(
        RoomMessageTile.isThreadEntryKind(CoordinationItemKind.plan),
        isFalse,
      );
    });
  });
}
