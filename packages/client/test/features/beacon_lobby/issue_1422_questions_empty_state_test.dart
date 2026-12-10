// Issue #1422: an empty Questions thread shows Questions empty copy for the
// author vs a recipient (#657), not the Discussion `beaconRoomEmpty*` strings.
// Real path: [BeaconLobbyChat] → [BeaconRoomBody] with faked lobby and room
// repositories only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/room_body_harness.dart'
    show RoomBodyHarnessPresenceCubit, RoomBodyHarnessProfileCubit;
import 'fake_lobby_port.dart';

const _beaconId = 'B1422';
const _authorId = 'Uauthor';
const _recipientId = 'Unina';

const _discussionBodyKey = 'beaconRoomEmptyBody';
const _questionsTitleKey = 'beaconLobbyChatEmptyTitle';
const _questionsBodyAuthorKey = 'beaconLobbyChatEmptyBodyAuthor';
const _questionsBodyRecipientKey = 'beaconLobbyChatEmptyBodyRecipient';

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

String _l10n(String locale, String key) {
  final value = _arb(locale)[key];
  expect(value, isA<String>(), reason: 'app_$locale.arb missing "$key"');
  return value as String;
}

Widget _app(Widget child, {required Locale locale}) => MaterialApp(
  theme: TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: locale,
  home: child,
);

Future<void> _pumpFrames(WidgetTester tester, [int frames = 24]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Opens [BeaconLobbyChat] as [viewerId] with an empty Questions thread.
Future<void> _pumpEmptyQuestions(
  WidgetTester tester,
  FakeLobbyPort port,
  String viewerId, {
  Locale locale = const Locale('en'),
}) async {
  final getIt = GetIt.I;
  await getIt.reset();
  addTearDown(getIt.reset);
  final effects = RecordingEffects();
  final profile = Profile(id: viewerId, displayName: viewerId);
  final profileCubit = RoomBodyHarnessProfileCubit(profile);
  final presenceCubit = RoomBodyHarnessPresenceCubit();
  getIt
    ..registerSingleton<ProfileCubit>(profileCubit)
    ..registerSingleton<PresenceCubit>(presenceCubit)
    ..registerSingleton<UiEffectPort>(effects)
    ..registerSingleton<BeaconThreadsCase>(
      roomCubitMakeCase(
        FakeBeaconThreadsRepository(userId: viewerId)..messages = const [],
      ),
    )
    ..registerSingleton<BeaconFactCardRepository>(
      FakeBeaconFactCardRepository(),
    )
    ..registerSingleton<CoordinationItemRoomSync>(CoordinationItemRoomSync())
    ..registerSingleton<PresenceRepository>(roomCubitFakePresenceRepository())
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(ClipboardImageRepository());

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: profileCubit),
        BlocProvider<PresenceCubit>.value(value: presenceCubit),
        BlocProvider<ScreenCubit>(create: (_) => ScreenCubit(effects)),
      ],
      child: _app(
        TenturaResponsiveScope(
          child: Scaffold(
            body: BlocProvider(
              create: (_) {
                final cubit = BeaconLobbyCubit(
                  lobbyCaseFor(port, FakeRealtimeSyncPort()),
                  effects,
                  beaconId: _beaconId,
                );
                unawaited(cubit.load());
                return cubit;
              },
              child: const BeaconLobbyChat(),
            ),
          ),
        ),
        locale: locale,
      ),
    ),
  );
  await _pumpFrames(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}

void main() {
  group('#1422 empty Questions empty state', () {
    test('Questions empty copy exists in en and ru', () {
      expect(_l10n('en', _questionsTitleKey), contains('No questions yet'));
      expect(
        _l10n('en', _questionsBodyAuthorKey),
        isNot(contains('helpers coordinate')),
      );
      expect(
        _l10n('ru', _questionsBodyRecipientKey),
        isNot(_l10n('en', _questionsBodyRecipientKey)),
      );
    });

    testWidgets('author: Questions copy, not Discussion body', (tester) async {
      final port = FakeLobbyPort(viewerId: _authorId, authorId: _authorId);
      await _pumpEmptyQuestions(tester, port, _authorId);

      expect(find.byKey(const Key('beaconRoomEmptyState')), findsOneWidget);
      expect(find.text(_l10n('en', _questionsTitleKey)), findsOneWidget);
      expect(find.text(_l10n('en', _questionsBodyAuthorKey)), findsOneWidget);
      expect(find.text(_l10n('en', _discussionBodyKey)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('recipient: Questions copy, not Discussion body', (
      tester,
    ) async {
      final port = FakeLobbyPort(viewerId: _recipientId, authorId: _authorId);
      await _pumpEmptyQuestions(tester, port, _recipientId);

      expect(find.byKey(const Key('beaconRoomEmptyState')), findsOneWidget);
      expect(find.text(_l10n('en', _questionsTitleKey)), findsOneWidget);
      expect(
        find.text(_l10n('en', _questionsBodyRecipientKey)),
        findsOneWidget,
      );
      expect(find.text(_l10n('en', _discussionBodyKey)), findsNothing);
    });

    testWidgets('phone RU: author empty Questions', (tester) async {
      await usePhoneSurface(tester);
      final port = FakeLobbyPort(viewerId: _authorId, authorId: _authorId);
      await _pumpEmptyQuestions(
        tester,
        port,
        _authorId,
        locale: const Locale('ru'),
      );

      final title = _l10n('ru', _questionsTitleKey);
      final body = _l10n('ru', _questionsBodyAuthorKey);
      expect(find.text(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.text(_l10n('ru', _discussionBodyKey)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone RU: recipient empty Questions', (tester) async {
      await usePhoneSurface(tester);
      final port = FakeLobbyPort(viewerId: _recipientId, authorId: _authorId);
      await _pumpEmptyQuestions(
        tester,
        port,
        _recipientId,
        locale: const Locale('ru'),
      );

      final title = _l10n('ru', _questionsTitleKey);
      final body = _l10n('ru', _questionsBodyRecipientKey);
      expect(find.text(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.text(_l10n('ru', _discussionBodyKey)), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
