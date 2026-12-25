import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/enums.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Me'),
  );

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _MockPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

Future<void> _pumpPlainTile(
  WidgetTester tester, {
  required void Function(RoomMessage message) onActions,
}) async {
  final message = RoomMessage(
    id: 'plain',
    beaconId: 'b1',
    authorId: 'u1',
    author: const Profile(id: 'u1', displayName: 'Ann'),
    body: 'Hello world',
    createdAt: DateTime.utc(2026),
  );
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
        home: Scaffold(
          body: Center(
            child: RoomMessageTile(
              message: message,
              myProfile: const Profile(id: 'viewer', displayName: 'Me'),
              onActionsPressed: onActions,
              onToggleReaction: (_, _) async {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapBody(WidgetTester tester) async {
  await tester.tap(
    find.textContaining('Hello', findRichText: true),
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

final _pollJson = jsonEncode({
  'id': 'poll-touch',
  'question': 'Which day works?',
  'pollType': 'single',
  'isAnonymous': false,
  'allowRevote': true,
  'myVariantIds': <String>[],
  'totalVotes': 0,
  'variants': [
    {'id': 'variant-sun', 'description': 'Sunday', 'votesCount': 0, 'voterIds': <String>[]},
    {'id': 'variant-sat', 'description': 'Saturday', 'votesCount': 0, 'voterIds': <String>[]},
  ],
});

RoomMessage _pollMessage() => RoomMessage(
  id: 'm-poll-touch',
  beaconId: 'b1',
  authorId: 'u1',
  author: const Profile(id: 'u1', displayName: 'Poll author'),
  body: 'Which day works?',
  createdAt: DateTime.utc(2026),
  linkedPollingId: 'poll-touch',
  pollDataJson: _pollJson,
);

class _FakePlatformRepository implements PlatformRepositoryPort {
  @override
  Future<String> getAppVersion() async => 'test';

  @override
  Future<String> getStringFromClipboard() async => '';

  @override
  Future<void> launchUri(Uri uri) async {}

  @override
  Future<void> launchUserLink(Uri uri) async {}
}

Widget _pollHarness(Widget child) => MultiBlocProvider(
  providers: [
    BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
    BlocProvider<PresenceCubit>.value(value: _MockPresenceCubit()),
    BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
  ],
  child: MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: MediaQuery(
      data: const MediaQueryData(size: Size(390, 900)),
      child: TenturaResponsiveScope(
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  ),
);

void main() {
  setUp(() async {
    await GetIt.I.reset();
    GetIt.I.registerSingleton<PlatformRepositoryPort>(
      _FakePlatformRepository(),
    );
  });

  testWidgets(
    'a touch tap on a text bubble does not open the action menu',
    (tester) async {
      final actions = <RoomMessage>[];
      await _pumpPlainTile(tester, onActions: actions.add);

      await _tapBody(tester);
      expect(actions, isEmpty);

      await tester.longPress(
        find.textContaining('Hello', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(actions, hasLength(1));
      expect(actions.single.id, 'plain');
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

  testWidgets(
    'a touch tap on a poll value votes and does not open the action menu',
    (tester) async {
      final message = _pollMessage();
      final actions = <RoomMessage>[];
      final votes = <List<String>>[];
      await tester.pumpWidget(
        _pollHarness(
          RoomMessageTile(
            message: message,
            myProfile: const Profile(id: 'viewer', displayName: 'Me'),
            onActionsPressed: actions.add,
            onVotePoll: (_, variantIds, {score}) async {
              votes.add(variantIds);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sunday'));
      await tester.pumpAndSettle();
      expect(votes, hasLength(1));
      expect(actions, isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}