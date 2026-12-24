import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

import '../../support/test_realtime_sync.dart';

const _pausedDelay = Duration(milliseconds: 30);

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 1));
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Timed out waiting for realtime status transition.');
}

void main() {
  test('production paused delay is 10 seconds (#1061)', () {
    expect(kRealtimePausedNoticeDelay, const Duration(seconds: 10));
  });

  test('brief reconnect stays quiet', () async {
    final realtime = buildTestRealtimeSync();
    final cubit = RealtimeStatusCubit.forTesting(
      realtime.case_,
      pausedDelay: _pausedDelay,
    );

    // Back before the paused delay, with no real wait in between: a sleep
    // here could outlast the delay on a busy machine and show the banner.
    realtime.port
      ..emitStatus(_status(RealtimeConnectionPhase.disconnected))
      ..emitStatus(_status(RealtimeConnectionPhase.authenticated));
    await Future<void>.delayed(_pausedDelay);

    expect(cubit.state.showPausedBanner, isFalse);
    await cubit.close();
    await realtime.port.dispose();
  });

  test(
    'a second disconnected status in one episode keeps the paused flag',
    () async {
      final realtime = buildTestRealtimeSync();
      final cubit = RealtimeStatusCubit.forTesting(
        realtime.case_,
        pausedDelay: _pausedDelay,
      );

      realtime.port.emitStatus(_status(RealtimeConnectionPhase.disconnected));
      await _waitFor(() => cubit.state.showPausedBanner);
      expect(cubit.state.showPausedBanner, isTrue);

      realtime.port.emitStatus(
        const RealtimeConnectionStatus(
          connectionEpoch: 1,
          phase: RealtimeConnectionPhase.connecting,
          accountId: 'U-me',
        ),
      );
      await _waitFor(
        () => cubit.state.phase == RealtimeConnectionPhase.connecting,
      );
      expect(cubit.state.showPausedBanner, isTrue);

      await cubit.close();
      await realtime.port.dispose();
    },
  );

  test(
    'A paused notice clears after catch-up on the replacement connection',
    () async {
      final realtime = buildTestRealtimeSync();
      final cubit = RealtimeStatusCubit.forTesting(
        realtime.case_,
        pausedDelay: _pausedDelay,
      );
      addTearDown(realtime.port.dispose);
      addTearDown(cubit.close);

      final authenticated = _status(RealtimeConnectionPhase.authenticated);
      realtime.port.emitStatus(authenticated);
      await _waitFor(
        () => cubit.state.phase == RealtimeConnectionPhase.authenticated,
      );
      realtime.port.emitStatus(_status(RealtimeConnectionPhase.disconnected));
      await _waitFor(() => cubit.state.showPausedBanner);

      const replacementEpoch = 3;
      realtime.port.emitStatus(
        authenticated.copyWith(connectionEpoch: replacementEpoch),
      );
      await _waitFor(
        () => cubit.state.phase == RealtimeConnectionPhase.authenticated,
      );
      expect(cubit.state.showPausedBanner, isTrue);
      expect(cubit.state.showBackOnlineBanner, isFalse);

      realtime.port.emitCatchUp(
        accountId: 'U-me',
        connectionEpoch: replacementEpoch,
      );
      await _waitFor(() => cubit.state.showBackOnlineBanner);
      expect(cubit.state.showPausedBanner, isFalse);
    },
  );

  group('A sustained realtime outage is one episode', () {
    test(
      'reconnect phases do not restart the paused delay or drop the notice',
      () {
        fakeAsync((clock) {
          final realtime = buildTestRealtimeSync();
          final cubit = RealtimeStatusCubit.forTesting(
            realtime.case_,
            pausedDelay: kRealtimePausedNoticeDelay,
          );
          final pausedTransitions = <bool>[];
          var paused = cubit.state.showPausedBanner;
          final subscription = cubit.stream.listen((state) {
            if (state.showPausedBanner != paused) {
              paused = state.showPausedBanner;
              pausedTransitions.add(paused);
            }
          });
          try {
            void phase(RealtimeConnectionPhase phase, int epoch) {
              realtime.port.emitStatus(
                RealtimeConnectionStatus(
                  phase: phase,
                  connectionEpoch: epoch,
                  accountId: 'U-me',
                ),
              );
              clock.flushMicrotasks();
            }

            phase(RealtimeConnectionPhase.authenticated, 1);
            phase(RealtimeConnectionPhase.disconnected, 1);
            clock.elapse(kRealtimePausedNoticeDelay ~/ 3);
            phase(RealtimeConnectionPhase.connecting, 1);
            clock.elapse(kRealtimePausedNoticeDelay ~/ 3);
            phase(RealtimeConnectionPhase.disconnected, 1);
            clock.elapse(
              kRealtimePausedNoticeDelay ~/ 3 + const Duration(milliseconds: 1),
            );
            final pausedAtDeadline = cubit.state.showPausedBanner;
            for (var epoch = 2; epoch <= 4; epoch++) {
              phase(RealtimeConnectionPhase.connecting, epoch);
              clock.elapse(kRealtimePausedNoticeDelay ~/ 4);
              phase(RealtimeConnectionPhase.authenticating, epoch);
              clock.elapse(kRealtimePausedNoticeDelay ~/ 4);
              phase(RealtimeConnectionPhase.disconnected, epoch);
            }
            clock.elapse(kRealtimePausedNoticeDelay);
            expect(pausedTransitions, [
              true,
            ], reason: 'One pause, with no gaps during retries');
            expect(
              pausedAtDeadline,
              isTrue,
              reason: 'The delay starts at the outage, not the last retry',
            );
          } finally {
            unawaited(subscription.cancel());
            unawaited(cubit.close());
            unawaited(realtime.port.dispose());
            clock.flushMicrotasks();
          }
        });
      },
    );

    test(
      'only catch-up clears a pause and gives one recovery; a later blip is quiet',
      () {
        fakeAsync((clock) {
          final realtime = buildTestRealtimeSync();
          const recoveryDuration = Duration(milliseconds: 100);
          final cubit = RealtimeStatusCubit.forTesting(
            realtime.case_,
            pausedDelay: _pausedDelay,
            backOnlineBannerDuration: recoveryDuration,
          );
          final transitions = <(bool, bool)>[];
          var previous = (false, false);
          final subscription = cubit.stream.listen((state) {
            final banners = (
              state.showPausedBanner,
              state.showBackOnlineBanner,
            );
            if (banners != previous) {
              transitions.add(banners);
              previous = banners;
            }
          });
          try {
            realtime.port.emitStatus(
              _status(RealtimeConnectionPhase.authenticated),
            );
            realtime.port.emitStatus(
              _status(RealtimeConnectionPhase.disconnected),
            );
            clock
              ..flushMicrotasks()
              ..elapse(_pausedDelay);
            expect(cubit.state.showPausedBanner, isTrue);

            realtime.port.emitStatus(
              _status(RealtimeConnectionPhase.authenticated),
            );
            clock.flushMicrotasks();
            final bannersBeforeCatchUp = (
              cubit.state.showPausedBanner,
              cubit.state.showBackOnlineBanner,
            );
            realtime.port.emitCatchUp(accountId: 'U-me', connectionEpoch: 1);
            clock
              ..flushMicrotasks()
              ..elapse(recoveryDuration);

            realtime.port.emitStatus(
              _status(RealtimeConnectionPhase.disconnected),
            );
            clock
              ..flushMicrotasks()
              ..elapse(_pausedDelay ~/ 2);
            realtime.port.emitStatus(
              _status(RealtimeConnectionPhase.authenticated),
            );
            realtime.port.emitCatchUp(accountId: 'U-me', connectionEpoch: 1);
            clock
              ..flushMicrotasks()
              ..elapse(_pausedDelay + recoveryDuration);

            expect(bannersBeforeCatchUp, (
              true,
              false,
            ), reason: 'Authentication is not catch-up');
            expect(transitions, [(true, false), (false, true), (false, false)]);
          } finally {
            unawaited(subscription.cancel());
            unawaited(cubit.close());
            unawaited(realtime.port.dispose());
            clock.flushMicrotasks();
          }
        });
      },
    );
  });

  test('unbound and accountless states never show outage UI', () async {
    final realtime = buildTestRealtimeSync();
    final cubit = RealtimeStatusCubit.forTesting(
      realtime.case_,
      pausedDelay: _pausedDelay,
    );

    realtime.port.emitStatus(
      const RealtimeConnectionStatus(
        connectionEpoch: 1,
        phase: RealtimeConnectionPhase.disconnected,
      ),
    );
    await Future<void>.delayed(_pausedDelay * 2);

    expect(cubit.state.showPausedBanner, isFalse);
    await cubit.close();
    await realtime.port.dispose();
  });
}

RealtimeConnectionStatus _status(RealtimeConnectionPhase phase) =>
    RealtimeConnectionStatus(
      connectionEpoch: 1,
      phase: phase,
      accountId: 'U-me',
    );
