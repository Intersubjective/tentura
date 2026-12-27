import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import '../my_work/my_work_test_support.dart' show buildStubAttentionCase;

/// What the Questions chat pane reads from GetIt on a wide showcase.
Future<void> registerQuestionsChat() async {
  final getIt = GetIt.I;
  void add<T extends Object>(T Function() create) {
    if (getIt.isRegistered<T>()) return;
    getIt.registerSingleton<T>(create());
    addTearDown(() => getIt.unregister<T>());
  }

  add<AttentionCase>(buildStubAttentionCase);
  add<BeaconFactCardRepository>(FakeBeaconFactCardRepository.new);
  add<CoordinationItemRoomSync>(CoordinationItemRoomSync.new);
  add<PresenceRepository>(roomCubitFakePresenceRepository);
}

/// Bounded: a chat holds animations that never settle.
Future<void> pumpBesideChat(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
