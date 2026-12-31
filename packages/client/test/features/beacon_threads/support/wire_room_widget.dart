import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart'
    show BlocProvider, MultiBlocProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart' show GetIt;
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart'
    show RoomCubit;
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart'
    show ProfileCubit;
import 'package:tentura/ui/bloc/presence_cubit.dart' show PresenceCubit;
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../support/phone_surface.dart';
import '../room_cubit_fakes.dart';
import 'room_body_harness.dart';
import 'room_hint_wire_harness.dart';

/// Renders the room over the real message repository on a phone-sized surface.
Future<({RoomCubit cubit, RoomHintWire wire})> pumpWireRoom(
  WidgetTester tester,
  RoomHintWireServer server, {
  Locale locale = const Locale('ru'),
  bool participantsOverWire = false,
  bool roomStateOverWire = false,
}) async {
  await usePhoneSurface(tester);
  await GetIt.I.reset();
  addTearDown(GetIt.I.reset);
  registerRoomCubitProfileCubit(roomHintWireViewerId);
  GetIt.I
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(ClipboardImageRepository());

  final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
  addTearDown(() => tester.runAsync(wire.close));
  final cubit = (await tester.runAsync(() async {
    final cubit = roomCubitForTest(
      RoomOverRealHintWireRepository(
        wire.repository,
        participantsOverWire: participantsOverWire,
        roomStateOverWire: roomStateOverWire,
      ),
      realtimeSyncCase: RealtimeSyncCase(wire.realtime),
    );
    addTearDown(() => tester.runAsync(cubit.close));
    await awaitRoomCubitLoad(cubit).timeout(const Duration(seconds: 5));
    cubit.syncBeaconStatus(BeaconStatus.open);
    return cubit;
  }))!;
  final profile = RoomBodyHarnessProfileCubit(
    const Profile(id: roomHintWireViewerId, displayName: 'Я'),
  );
  final presence = RoomBodyHarnessPresenceCubit();
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider.value(value: cubit),
        BlocProvider<ProfileCubit>.value(value: profile),
        BlocProvider<PresenceCubit>.value(value: presence),
      ],
      child: MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const TenturaResponsiveScope(
          child: Scaffold(body: BeaconRoomBody(enableComposer: false)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return (cubit: cubit, wire: wire);
}
