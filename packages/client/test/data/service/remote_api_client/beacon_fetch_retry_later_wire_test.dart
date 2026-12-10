import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';

import 'retry_later_wire_support.dart';

// When BeaconFetchById keeps answering with admission backoff (1704), the
// transport stack must surface RemoteApiRetryLaterException after retries —
// not GraphQLNoDataException (#1436 investigation).

void main() {
  test(
    'BeaconFetchById that keeps returning 1704 ends with retry-later, not no-data',
    () async {
      final server = stubServer((call, attempt) => retryLaterResponse(15));

      Object? failure;
      await withRemote(server.client, (remote) async {
        final repository = BeaconRepository(remote, _QuietRealtimePort());
        try {
          await repository.fetchBeaconById('Bbusy');
        } on Object catch (error) {
          failure = error;
        }
      });

      expect(failure, isA<RemoteApiRetryLaterException>());
      expect(
        server.calls.map((c) => c.operation).toSet(),
        contains('BeaconFetchById'),
      );
      expect(server.calls.length, inInclusiveRange(2, 3));
    },
  );
}

final class _QuietRealtimePort implements RealtimeSyncPort {
  @override
  Stream<RealtimeCatchUp> get catchUps => const Stream.empty();

  @override
  Stream<RealtimeConnectionStatus> get connectionStatuses =>
      const Stream.empty();

  @override
  Stream<RealtimeEntityChange> get entityChanges => const Stream.empty();

  @override
  Future<void> dispose() async {}

  @override
  void requestCatchUp(RealtimeCatchUpReason reason) {}
}
