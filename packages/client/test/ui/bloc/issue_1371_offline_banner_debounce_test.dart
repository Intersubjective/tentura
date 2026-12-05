import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import '../../support/test_realtime_sync.dart';

const _authenticated = RealtimeConnectionStatus(
  connectionEpoch: 1,
  phase: RealtimeConnectionPhase.authenticated,
  accountId: 'U-me',
);

const _pausedDelay = Duration(milliseconds: 30);

/// #1371: debounced offline banner, probe recovery, back-online flash.
void main() {
  group('issue #1371 offline banner debounce', () {
    test('a stale offline flag at start never shows the banner', () {
      fakeAsync((async) {
        final realtime = buildTestRealtimeSync();
        addTearDown(() async => realtime.port.dispose());
        final reachability = NetworkReachability.forTesting(
          initialOnline: false,
          probe: () async => true,
        );
        addTearDown(() async => reachability.dispose());

        final cubit = RealtimeStatusCubit.forTesting(
          realtime.case_,
          pausedDelay: _pausedDelay,
          reachability: reachability,
        );
        addTearDown(() async => cubit.close());

        realtime.port.emitStatus(_authenticated);
        async.flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isFalse);

        async
          ..elapse(kOfflineBannerShowDelay)
          ..flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isFalse);
        expect(reachability.isOnline, isTrue);
      });
    });

    test('a real outage shows the banner only after the delay', () {
      fakeAsync((async) {
        final realtime = buildTestRealtimeSync();
        addTearDown(() async => realtime.port.dispose());
        final reachability = NetworkReachability.forTesting();
        addTearDown(() async => reachability.dispose());

        final cubit = RealtimeStatusCubit.forTesting(
          realtime.case_,
          pausedDelay: _pausedDelay,
          reachability: reachability,
        );
        addTearDown(() async => cubit.close());

        realtime.port.emitStatus(_authenticated);
        reachability.reportTransportFailure();
        async.flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isFalse);

        async
          ..elapse(kOfflineBannerShowDelay - const Duration(milliseconds: 1))
          ..flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isFalse);

        async
          ..elapse(const Duration(milliseconds: 1))
          ..flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isTrue);
      });
    });

    test('going online before the delay cancels the pending banner', () {
      fakeAsync((async) {
        final realtime = buildTestRealtimeSync();
        addTearDown(() async => realtime.port.dispose());
        final reachability = NetworkReachability.forTesting();
        addTearDown(() async => reachability.dispose());

        final cubit = RealtimeStatusCubit.forTesting(
          realtime.case_,
          pausedDelay: _pausedDelay,
          reachability: reachability,
        );
        addTearDown(() async => cubit.close());

        reachability.reportTransportFailure();
        async.elapse(const Duration(seconds: 1));
        reachability.reportSuccess();
        async
          ..elapse(kOfflineBannerShowDelay)
          ..flushMicrotasks();

        expect(cubit.state.showOfflineBanner, isFalse);
      });
    });

    test('probe recovery hides the banner without an online event', () {
      fakeAsync((async) {
        final realtime = buildTestRealtimeSync();
        addTearDown(() async => realtime.port.dispose());
        var serverUp = false;
        final reachability = NetworkReachability.forTesting(
          probe: () async => serverUp,
        );
        addTearDown(() async => reachability.dispose());

        final cubit = RealtimeStatusCubit.forTesting(
          realtime.case_,
          pausedDelay: _pausedDelay,
          reachability: reachability,
        );
        addTearDown(() async => cubit.close());

        reachability.reportTransportFailure();
        async
          ..elapse(kOfflineBannerShowDelay)
          ..flushMicrotasks();
        expect(cubit.state.showOfflineBanner, isTrue);

        serverUp = true;
        async
          ..elapse(
            NetworkReachability.probeFirstDelay + const Duration(seconds: 1),
          )
          ..flushMicrotasks();

        expect(cubit.state.showOfflineBanner, isFalse);
        expect(cubit.state.showBackOnlineBanner, isTrue);

        async
          ..elapse(kBackOnlineBannerDuration)
          ..flushMicrotasks();
        expect(cubit.state.showBackOnlineBanner, isFalse);
      });
    });

    test('reachability probes with backoff while offline', () {
      fakeAsync((async) {
        var probes = 0;
        final reachability = NetworkReachability.forTesting(
          probe: () async {
            probes++;
            return false;
          },
        )..reportTransportFailure();
        addTearDown(() async => reachability.dispose());

        async
          ..elapse(const Duration(seconds: 8))
          ..flushMicrotasks();

        expect(probes, greaterThanOrEqualTo(2));
        expect(reachability.isOnline, isFalse);

        unawaited(reachability.dispose());
      });
    });
  });
}
