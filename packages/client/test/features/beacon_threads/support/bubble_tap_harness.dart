import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/coordination_item.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

const _viewer = Profile(id: 'viewer', displayName: 'Me');
const _author = Profile(id: 'u1', displayName: 'Ann');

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

/// What the message tile reported to its room.
class BubbleTapLog {
  final actions = <String>[];
  final items = <String>[];
  final votes = <({List<String> variants, int? score})>[];
}

RoomMessage tapTextMessage() => RoomMessage(
  id: 'plain',
  beaconId: 'b1',
  authorId: _author.id,
  author: _author,
  body: 'Hello world',
  createdAt: DateTime.utc(2026),
);

RoomMessage tapPollMessage(PollType type) => RoomMessage(
  id: 'poll',
  beaconId: 'b1',
  authorId: _author.id,
  author: _author,
  body: 'Which day works?',
  createdAt: DateTime.utc(2026),
  linkedPollingId: 'poll-touch',
  pollDataJson: jsonEncode({
    'id': 'poll-touch',
    'question': 'Which day works?',
    'pollType': type.name,
    'isAnonymous': false,
    'allowRevote': true,
    'myVariantIds': <String>[],
    'totalVotes': 0,
    'variants': [
      for (final day in ['Sunday', 'Saturday'])
        {
          'id': day,
          'description': day,
          'votesCount': 0,
          'voterIds': <String>[],
        },
    ],
  }),
);

/// A message that became a coordination item: a tap opens the item.
RoomMessage tapLinkedMessage() => tapTextMessage().copyWith(
  linkedItemId: 'item1',
  linkedEventKind: CoordinationItemEventKind.created.value,
  linkedItemLinkedMessageId: 'plain',
  linkedItemKind: CoordinationItemKind.ask.value,
  linkedItemStatus: CoordinationItemStatus.open.value,
  linkedItemCreatorId: _author.id,
  linkedItemCreatedAt: DateTime.utc(2026),
  linkedItemUpdatedAt: DateTime.utc(2026),
);

/// The body text of [tapTextMessage].
final tapText = find.textContaining('Hello', findRichText: true);

Future<BubbleTapLog> pumpTapTile(
  WidgetTester tester,
  RoomMessage message,
) async {
  final log = BubbleTapLog();
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
        BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: SingleChildScrollView(
              child: RoomMessageTile(
                message: message,
                myProfile: _viewer,
                onActionsPressed: (m) => log.actions.add(m.id),
                onOpenCoordinationItem: (item) => log.items.add(item.id),
                onToggleReaction: (_, _) async {},
                onVotePoll: (_, variants, {score}) async =>
                    log.votes.add((variants: variants, score: score)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return log;
}
