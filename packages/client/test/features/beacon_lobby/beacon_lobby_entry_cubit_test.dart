import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/ui/bloc/beacon_lobby_entry_cubit.dart';

import '../../support/burst_coalescer_test_timing.dart';
import 'fake_lobby_port.dart';

const _retryDelays = [
  Duration(milliseconds: 10),
  Duration(milliseconds: 20),
  Duration(milliseconds: 30),
];

/// Every access call fails until [remaining] retry budget is exhausted.
final class _FailAccessPort extends FakeLobbyPort {
  _FailAccessPort({required super.viewerId});

  int remaining = 999;

  @override
  Future<BeaconLobbyAccess> access(String beaconId) async {
    calls.add('access');
    if (remaining-- > 0) throw Exception('network');
    return super.access(beaconId);
  }
}

BeaconLobbyEntryCubit _entryCubit(FakeLobbyPort port, FakeRealtimeSyncPort sync) =>
    BeaconLobbyEntryCubit(
      lobbyCaseFor(port, sync),
      beaconId: 'B1',
      retryDelays: _retryDelays,
    );

void main() {
  late FakeRealtimeSyncPort sync;

  setUp(() => sync = FakeRealtimeSyncPort());
  tearDown(() => sync.dispose());

  test('a message hint re-reads access for the entry count', () async {
    final port = FakeLobbyPort(viewerId: 'Unina')..messageCount = 1;
    final c = _entryCubit(port, sync);
    await c.load();
    expect(c.state?.messageCount, 1);
    final reads = port.calls.where((c) => c == 'access').length;
    port.messageCount = 4;
    sync.hint(RealtimeEntityKind.roomMessage, 'B1');
    await pumpAfterHintBurst();
    expect(port.calls.where((c) => c == 'access').length, greaterThan(reads));
    expect(c.state?.messageCount, 4);
    await c.close();
  });

  for (final (label, kind) in [
    ('forward', RealtimeEntityKind.forward),
    ('inbox', RealtimeEntityKind.inboxItem),
    ('beacon status', RealtimeEntityKind.beacon),
    ('block', RealtimeEntityKind.constellationField),
  ]) {
    test('a $label hint re-reads access', () async {
      final port = FakeLobbyPort(viewerId: 'Unina');
      final c = _entryCubit(port, sync);
      await c.load();
      final reads = port.calls.where((x) => x == 'access').length;
      port
        ..canPost = false
        ..limitReason = BeaconLobbyLimitReason.declined;
      final aggregate = kind == RealtimeEntityKind.constellationField
          ? 'Ublocked'
          : 'B1';
      sync.hint(kind, aggregate);
      await pumpAfterHintBurst();
      expect(port.calls.where((x) => x == 'access').length, reads + 1);
      expect(c.state?.canPost, isFalse);
      await c.close();
    });
  }

  test('realtime catch-up re-reads access', () async {
    final port = FakeLobbyPort(viewerId: 'Unina');
    final c = _entryCubit(port, sync);
    await c.load();
    final reads = port.calls.where((x) => x == 'access').length;
    port.messageCount = 9;
    sync.emitCatchUp();
    await pumpAfterHintBurst();
    expect(port.calls.where((x) => x == 'access').length, reads + 1);
    expect(c.state?.messageCount, 9);
    await c.close();
  });

  test('failed reads retry up to the configured limit, then stop', () {
    fakeAsync((async) {
      final port = _FailAccessPort(viewerId: 'Unina');
      final c = _entryCubit(port, sync);
      unawaited(c.load());
      async.elapse(const Duration(seconds: 1));
      expect(port.calls.where((x) => x == 'access').length, 1 + _retryDelays.length);
      expect(c.state, isNull);
      async.elapse(const Duration(seconds: 5));
      expect(
        port.calls.where((x) => x == 'access').length,
        1 + _retryDelays.length,
      );
      unawaited(c.close());
    });
  });

  test('overlapping hints coalesce into one follow-up read per burst', () async {
    final port = FakeLobbyPort(viewerId: 'Unina');
    final c = _entryCubit(port, sync);
    await c.load();
    port.messageCount = 2;
    final before = port.calls.where((x) => x == 'access').length;
    sync
      ..hint(RealtimeEntityKind.roomMessage, 'B1')
      ..hint(RealtimeEntityKind.roomMessage, 'B1')
      ..hint(RealtimeEntityKind.roomMessage, 'B1');
    await pumpAfterHintBurst();
    expect(
      port.calls.where((x) => x == 'access').length,
      before + 1,
    );
    expect(c.state?.messageCount, 2);
    await c.close();
  });

  test('close cancels the retry timer and hint subscription', () {
    fakeAsync((async) {
      final port = FakeLobbyPort(viewerId: 'Unina')..failNext = true;
      final c = _entryCubit(port, sync);
      unawaited(c.load());
      async.elapse(Duration.zero);
      final readsBeforeClose =
          port.calls.where((x) => x == 'access').length;
      unawaited(c.close());
      port.failNext = false;
      async.elapse(const Duration(minutes: 1));
      sync.hint(RealtimeEntityKind.roomMessage, 'B1');
      async.elapse(Duration.zero);
      expect(
        port.calls.where((x) => x == 'access').length,
        readsBeforeClose,
      );
    });
  });
}
