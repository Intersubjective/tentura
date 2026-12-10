// Discussion chat first load (#1420): a parallel desk read that fails with
// admission backoff must show localized copy, not ParallelWaitError.toString().
//
// Real path: production RoomCubit + BeaconThreadsCase; only
// BeaconThreadsRepository.fetchParticipants is faked to throw after messages
// loaded, matching the eight-way `.wait` in RoomCubit._fetchFullSnapshot.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/parallel_wait_failure.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'room_cubit_fakes.dart';
import 'support/room_body_harness.dart';

class _ParticipantsRetryLaterRepository extends FakeBeaconThreadsRepository {
  _ParticipantsRetryLaterRepository() : super(userId: kRoomCubitFakeMyUserId);

  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) async {
    throw const RemoteApiRetryLaterException(Duration(milliseconds: 250));
  }
}

Future<void> _pumpRoomWithCubit(
  WidgetTester tester,
  RoomCubit cubit, {
  required Locale locale,
}) async {
  await tester.pumpPeopleTagsWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<RoomCubit>.value(value: cubit),
        BlocProvider<ProfileCubit>.value(
          value: RoomBodyHarnessProfileCubit(
            const Profile(id: kRoomCubitFakeMyUserId, displayName: 'Me'),
          ),
        ),
        BlocProvider<PresenceCubit>.value(
          value: RoomBodyHarnessPresenceCubit(),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const MediaQuery(
          data: MediaQueryData(size: kPhoneSurface),
          child: TenturaResponsiveScope(
            child: Scaffold(body: BeaconRoomBody()),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parallel wait causes', () {
    test('eight-branch record wait unwraps retry-later', () async {
      ParallelWaitError<Object?, Object?> failure;
      try {
        await (
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.value(),
          Future<void>.error(
            const RemoteApiRetryLaterException(Duration(milliseconds: 100)),
          ),
        ).wait;
        fail('expected parallel failure');
        // ParallelWaitError is the failure shape under test.
        // ignore: avoid_catching_errors
      } on ParallelWaitError<Object?, Object?> catch (error) {
        failure = error;
      }

      final causes = parallelWaitCauses(failure);
      expect(causes, isNotNull);
      expect(causes, hasLength(1));
      expect(causes!.single, isA<RemoteApiRetryLaterException>());

      final l10n = lookupL10n(const Locale('en'));
      final details = describeScreenLoadError(error: failure, l10n: l10n);
      expect(
        details.message,
        const RemoteApiRetryLaterException(Duration.zero).toEn,
      );
      expect(details.message, isNot(contains('ParallelWaitError')));
    });
  });

  group('room discussion load error panel', () {
    Future<RoomCubit> pumpLocale(WidgetTester tester, Locale locale) async {
      await usePhoneSurface(tester);
      final getIt = GetIt.I;
      await getIt.reset();
      registerRoomCubitProfileCubit(kRoomCubitFakeMyUserId);
      getIt
        ..registerSingleton<ImageRepository>(ImageRepository())
        ..registerSingleton<ClipboardImageRepository>(
          ClipboardImageRepository(),
        );
      final cubit = roomCubitForTest(
        _ParticipantsRetryLaterRepository(),
        effects: FakeUiEffectPort(),
      );
      await _pumpRoomWithCubit(tester, cubit, locale: locale);
      if (cubit.state.status is StateIsLoading) {
        await cubit.stream.firstWhere((s) => s.status is! StateIsLoading);
      }
      expect(
        cubit.state.loadError,
        isA<ParallelWaitError<Object?, Object?>>(),
      );
      await tester.pumpAndSettle();
      return cubit;
    }

    testWidgets('EN 375x667 shows localized busy text without wrapper name', (
      tester,
    ) async {
      final cubit = await pumpLocale(tester, const Locale('en'));

      expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
      expect(
        find.text(const RemoteApiRetryLaterException(Duration.zero).toEn),
        findsOneWidget,
      );
      expect(find.textContaining('ParallelWaitError'), findsNothing);
      expect(cubit.state.loadError, isNotNull);
    });

    testWidgets('RU 375x667 shows localized busy text without wrapper name', (
      tester,
    ) async {
      await pumpLocale(tester, const Locale('ru'));

      expect(find.byType(ScreenLoadErrorPanel), findsOneWidget);
      expect(
        find.text(const RemoteApiRetryLaterException(Duration.zero).toRu),
        findsOneWidget,
      );
      expect(find.textContaining('ParallelWaitError'), findsNothing);
    });
  });
}
