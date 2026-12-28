import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/constellation_field_wire_fixture.dart';
import 'fixtures/field_viewer_session.dart';

// Move past both the lazy window and the small per-account jitter. These
// advances drive the fake clock and scheduler, not wall time.
const _pastLazyWindow = Duration(minutes: 5, seconds: 5);
const _catchUpWindow = Duration(seconds: 5);

FieldViewerSession _session(WidgetTester tester) {
  late final FieldViewerSession session;
  // The response closure reads the session it belongs to. The session counts a
  // read before asking for its response, so read N returns `peer-N`.
  // ignore: join_return_with_assignment
  session = FieldViewerSession(
    tester,
    fieldResponse: () => constellationFieldWire(
      now: DateTime.utc(2026, 12, 1, 0, session.fullFieldReads),
      viewerId: 'a',
      contacts: {'peer-${session.fullFieldReads}': 'Мария'},
      phantoms: const [],
    ),
  );
  return session;
}

/// The combined visibility as the store answers it right now. The account is
/// signed in throughout, so being able to fetch means being visible.
bool _visibleNow(FieldViewerSession session) => session.fixture.store.canFetch;

/// Reports [state] through the binding and delivers what the store publishes.
Future<void> _lifecycle(
  FieldViewerSession session,
  AppLifecycleState state,
) async {
  session.tester.binding.handleAppLifecycleStateChanged(state);
  await session.pump();
}

/// The state the app is in before the Field opens.
void _openingState(WidgetTester tester, AppLifecycleState state) =>
    tester.binding.handleAppLifecycleStateChanged(state);

void _expectLoaded(FieldViewerSession session, int read) {
  expect(session.fullFieldReads, read);
  expect(session.field.state.field?.peers.map((peer) => peer.id), [
    'peer-$read',
  ]);
}

/// What the store publishes from now on.
List<bool> Function() _watchVisibility(FieldViewerSession session) {
  final from = session.visibilityEvents.length;
  return () => session.visibilityEvents.sublist(from);
}

void main() {
  testWidgets(
    'a hidden Field defers a lazy refresh and loads it once on resume',
    (
      tester,
    ) async {
      _openingState(tester, AppLifecycleState.resumed);
      final session = _session(tester);
      await session.run(() async {
        _expectLoaded(session, 1);
        final events = _watchVisibility(session);
        await _lifecycle(session, AppLifecycleState.hidden);
        final hidden = _visibleNow(session);
        session.emitFieldHint();
        await session.pump();
        await session.advanceTime(_pastLazyWindow);
        _expectLoaded(session, 1);

        await _lifecycle(session, AppLifecycleState.resumed);
        final resumed = _visibleNow(session);
        await session.advanceTime(_catchUpWindow);
        _expectLoaded(session, 2);
        expect(events(), [false, true]);
        expect([hidden, resumed], [false, true]);
      }, compact: true);
    },
  );

  testWidgets('a Field opened while hidden waits for resume to load', (
    tester,
  ) async {
    _openingState(tester, AppLifecycleState.hidden);
    final session = _session(tester);
    await session.run(() async {
      final initiallyVisible = _visibleNow(session);
      expect(initiallyVisible, isFalse);
      expect(session.fullFieldReads, 0);
      expect(session.field.state.field, isNull);
      await _lifecycle(session, AppLifecycleState.resumed);
      final resumed = _visibleNow(session);
      await session.advanceTime(_catchUpWindow);
      _expectLoaded(session, 1);
      expect([initiallyVisible, resumed], [false, true]);
    });
  });

  testWidgets('a visible lease cannot keep a hidden tab visible', (
    tester,
  ) async {
    _openingState(tester, AppLifecycleState.resumed);
    final session = _session(tester);
    await session.run(() async {
      _expectLoaded(session, 1);
      final otherLease = session.fixture.store.lease()..setVisible(false);
      try {
        final events = _watchVisibility(session);
        final before = _visibleNow(session);
        await _lifecycle(session, AppLifecycleState.hidden);
        final after = _visibleNow(session);
        await session.pump();
        expect(events(), [false]);
        expect([before, after], [true, false]);
      } finally {
        otherLease.dispose();
      }
    });
  });

  testWidgets('losing focus keeps the Field visible and its lazy refresh due', (
    tester,
  ) async {
    _openingState(tester, AppLifecycleState.resumed);
    final session = _session(tester);
    await session.run(() async {
      _expectLoaded(session, 1);
      final events = _watchVisibility(session);
      final before = _visibleNow(session);
      await _lifecycle(session, AppLifecycleState.inactive);
      final inactive = _visibleNow(session);
      await session.advanceTime(_catchUpWindow);
      _expectLoaded(session, 1);
      session.emitFieldHint();
      await session.pump();
      await session.advanceTime(_pastLazyWindow);
      _expectLoaded(session, 2);
      expect(events(), isEmpty);
      expect([before, inactive], [true, true]);
    });
  });

  testWidgets(
    'time passing while unfocused does not owe the Field a catch-up',
    (
      tester,
    ) async {
      _openingState(tester, AppLifecycleState.resumed);
      final session = _session(tester);
      await session.run(() async {
        _expectLoaded(session, 1);
        final events = _watchVisibility(session);
        await _lifecycle(session, AppLifecycleState.inactive);
        // Without a hint a Field that stays visible has nothing due.
        await session.advanceTime(_pastLazyWindow);
        _expectLoaded(session, 1);
        await _lifecycle(session, AppLifecycleState.resumed);
        await session.advanceTime(_catchUpWindow);
        _expectLoaded(session, 1);
        expect(events(), isEmpty);
        expect(_visibleNow(session), isTrue);
      });
    },
  );

  for (final state in [AppLifecycleState.paused, AppLifecycleState.detached]) {
    testWidgets(
      'the Field becomes hidden on ${state.name} and visible on resume',
      (
        tester,
      ) async {
        _openingState(tester, AppLifecycleState.resumed);
        final session = _session(tester);
        await session.run(() async {
          _expectLoaded(session, 1);
          final events = _watchVisibility(session);
          final before = _visibleNow(session);
          await _lifecycle(session, state);
          final backgrounded = _visibleNow(session);
          await session.pump();
          await _lifecycle(session, AppLifecycleState.resumed);
          final resumed = _visibleNow(session);
          await session.pump();
          expect(events(), [false, true]);
          expect([before, backgrounded, resumed], [true, false, true]);
        });
      },
    );
  }

  for (final hasHint in [true, false]) {
    final cause = hasHint ? 'a hidden hint' : 'an elapsed lazy window';
    testWidgets('returning focus catches up once after $cause', (tester) async {
      _openingState(tester, AppLifecycleState.resumed);
      final session = _session(tester);
      await session.run(() async {
        _expectLoaded(session, 1);
        final events = _watchVisibility(session);
        await _lifecycle(session, AppLifecycleState.hidden);
        final hidden = _visibleNow(session);
        if (hasHint) {
          session.emitFieldHint();
          await session.pump();
        } else {
          await session.advanceTime(_pastLazyWindow);
        }
        _expectLoaded(session, 1);

        await _lifecycle(session, AppLifecycleState.inactive);
        final inactive = _visibleNow(session);
        await session.advanceTime(_catchUpWindow);
        _expectLoaded(session, 2);
        await _lifecycle(session, AppLifecycleState.resumed);
        final resumed = _visibleNow(session);
        await session.advanceTime(_pastLazyWindow);
        _expectLoaded(session, 2);
        expect(events(), [false, true]);
        expect([hidden, inactive, resumed], [false, true, true]);
      });
    });
  }

  testWidgets('a short hide without stale data does not reload the Field', (
    tester,
  ) async {
    _openingState(tester, AppLifecycleState.resumed);
    final session = _session(tester);
    await session.run(() async {
      _expectLoaded(session, 1);
      final events = _watchVisibility(session);
      await _lifecycle(session, AppLifecycleState.hidden);
      final hidden = _visibleNow(session);
      await session.advanceTime(const Duration(minutes: 1));
      _expectLoaded(session, 1);
      await _lifecycle(session, AppLifecycleState.resumed);
      final resumed = _visibleNow(session);
      await session.advanceTime(_catchUpWindow);
      _expectLoaded(session, 1);
      expect(events(), [false, true]);
      expect([hidden, resumed], [false, true]);
    });
  });

  for (final state in [null, AppLifecycleState.resumed]) {
    final condition = state == null
        ? 'before any lifecycle report'
        : 'while resumed';
    testWidgets('opening the Field $condition loads it visibly', (
      tester,
    ) async {
      if (state == null) {
        tester.binding.resetInternalState();
      } else {
        _openingState(tester, state);
      }
      expect(tester.binding.lifecycleState, state);
      final session = _session(tester);
      await session.run(() async {
        _expectLoaded(session, 1);
        expect(_visibleNow(session), isTrue);
      });
    });
  }

  testWidgets('reopening the Field after a hidden close loads it visibly', (
    tester,
  ) async {
    _openingState(tester, AppLifecycleState.resumed);
    final session = _session(tester);
    await session.run(() async {
      _expectLoaded(session, 1);
      final original = session.field;
      await _lifecycle(session, AppLifecycleState.hidden);
      final hidden = _visibleNow(session);
      await session.unmount();
      expect(original.isClosed, isTrue);
      await _lifecycle(session, AppLifecycleState.resumed);
      expect(session.fullFieldReads, 1);

      await session.mount();
      expect(session.field, isNot(same(original)));
      _expectLoaded(session, 2);
      expect([hidden, _visibleNow(session)], [false, true]);
    });
  });

  testWidgets(
    'resuming the app does not show or refresh a hidden Field screen',
    (
      tester,
    ) async {
      _openingState(tester, AppLifecycleState.resumed);
      final session = _session(tester);
      await session.run(() async {
        _expectLoaded(session, 1);
        session.field.setVisible(false);
        await session.pump();
        final screenHidden = _visibleNow(session);
        final events = _watchVisibility(session);
        await _lifecycle(session, AppLifecycleState.hidden);
        session.emitFieldHint();
        await session.pump();
        await session.advanceTime(_pastLazyWindow);
        _expectLoaded(session, 1);
        await _lifecycle(session, AppLifecycleState.resumed);
        final appResumed = _visibleNow(session);
        await session.advanceTime(_catchUpWindow);
        _expectLoaded(session, 1);
        expect(events(), isEmpty);

        session.field.setVisible(true);
        await session.advanceTime(_catchUpWindow);
        _expectLoaded(session, 2);
        expect(
          [screenHidden, appResumed, _visibleNow(session)],
          [false, false, true],
        );
      });
    },
  );
}
