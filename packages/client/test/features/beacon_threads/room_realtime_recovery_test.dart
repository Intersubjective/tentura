import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';

import '../../support/eventually.dart';
import 'support/room_hint_wire_harness.dart';
import 'support/wire_room_widget.dart';

void main() {
  testWidgets(
    'Resume signals during an outage cause one room refresh after reconnect',
    _outageThenReconnect,
  );

  // The gate test above checks "exactly one" when the first refresh lands.
  // A stray second catch-up or read would come later, from a coalescing
  // window (BurstCoalescer, 2.5 s). The harness runs on the real clock
  // (runAsync: the wire's socket and Ferry streams), so fake time cannot
  // drive that window here; this copy watches it on the wall clock and runs
  // in timing-sweep only.
  testWidgets(
    'Resume signals during an outage: no second refresh within the '
    'coalescing window',
    (tester) => _outageThenReconnect(
      tester,
      strayWindow: BurstCoalescer.window + const Duration(milliseconds: 500),
    ),
    tags: ['timing'],
  );
}

Future<void> _outageThenReconnect(
  WidgetTester tester, {
  Duration? strayWindow,
}) async {
  const missedMessage = 'Увидимся завтра';
  final message = find.textContaining(missedMessage, findRichText: true);
  final server = RoomHintWireServer()
    ..messageRows = [
      roomHintWireMessageRow(
        id: 'Mbefore00001',
        authorId: 'Uauthor000001',
        authorTitle: 'Анна',
        createdAt: '2026-06-30T12:00:00Z',
        body: 'Проверка связи',
      ),
    ];
  final (:cubit, :wire) = await pumpWireRoom(tester, server);
  final sync = RealtimeSyncCase(wire.realtime);
  final catchUps = <RealtimeCatchUp>[];
  int messageReads() =>
      server.queried.where((q) => q == 'RoomMessageList').length;
  expect(
    find.textContaining('Проверка связи', findRichText: true),
    findsOneWidget,
  );
  expect(message, findsNothing);
  final initialReads = messageReads();
  late int outageReads;
  late int outageCatchUps;

  await tester.runAsync(() async {
    Future<void> connect(
      RealtimeSocketConnectionState state,
      RealtimeConnectionPhase phase,
    ) async {
      final reached = sync.connectionStatuses.firstWhere(
        (s) => s.phase == phase,
      );
      wire.socket.connections.add(state);
      await reached.timeout(const Duration(seconds: 2));
    }

    final subscription = sync.catchUps.listen(catchUps.add);
    addTearDown(() => tester.runAsync(subscription.cancel));
    await connect(
      RealtimeSocketConnectionState.disconnected,
      RealtimeConnectionPhase.disconnected,
    );
    // The server commits the message while it cannot send this viewer a
    // socket frame. The authoritative room snapshot must recover it.
    server.messageRows.add(
      roomHintWireMessageRow(
        id: 'Moutage00001',
        authorId: 'Uauthor000002',
        authorTitle: 'Ольга',
        createdAt: '2026-06-30T12:01:00Z',
        body: missedMessage,
      ),
    );
    for (var attempt = 0; attempt < 3; attempt++) {
      await connect(
        RealtimeSocketConnectionState.reconnecting,
        RealtimeConnectionPhase.connecting,
      );
      sync
        ..requestCatchUp(RealtimeCatchUpReason.appResumed)
        ..requestCatchUp(RealtimeCatchUpReason.webVisibilityRestored);
      await connect(
        RealtimeSocketConnectionState.disconnected,
        RealtimeConnectionPhase.disconnected,
      );
      // Space the triggers far enough apart that a short burst buffer
      // cannot accidentally satisfy coalescing for the entire outage.
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }
    outageReads = messageReads() - initialReads;
    outageCatchUps = catchUps.length;
    await connect(
      RealtimeSocketConnectionState.reconnected,
      RealtimeConnectionPhase.authenticating,
    );
    final authenticated = sync.connectionStatuses.firstWhere(
      (s) => s.isAuthenticated,
    );
    wire.socket.frames.add(
      jsonEncode({
        'type': 'auth',
        'intent': 'sign_in',
        'result': 'success',
      }),
    );
    await authenticated.timeout(const Duration(seconds: 30));
    // Wait for the catch-up read to land, not for a fixed time.
    await eventually(
      () => cubit.state.messages.any((m) => m.id == 'Moutage00001'),
    );
    if (strayWindow != null) await Future<void>.delayed(strayWindow);
  });
  await tester.pumpAndSettle();
  expect(
    cubit.state.messages.where((m) => m.id == 'Moutage00001'),
    hasLength(1),
  );
  expect(message, findsOneWidget);
  expect(tester.takeException(), isNull);
  expect(
    (
      outageCatchUps,
      outageReads,
      catchUps.length,
      messageReads() - initialReads,
    ),
    (0, 0, 1, 1),
    reason:
        'One catch-up and one authoritative room read, both after reconnect',
  );
  expect(catchUps.single.accountId, roomHintWireViewerId);
}
