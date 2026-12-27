@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import '../../../../client/test/support/quiet_forwards_contract.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/quiet_forwards_api.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _fortnight = Duration(days: 14);

/// Whatever changes a viewer's offers or quiets tells all of the viewer's
/// open sessions to read again, once it is stored. Nobody else is told, and
/// the hint does not say what changed.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_REALTIME_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_rt',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;
  late QuietForwardsApi api;
  late QuietHints hints;

  setUpAll(() async {
    app = await QuietForwardsHarness.start(target, connections: 4);
    api = QuietForwardsApi(app.app);
    hints = await app.listen();
  });
  setUp(() => app.reset());
  tearDownAll(() async {
    await hints.stop();
    await app.stop();
  });

  Future<void> removals(int times) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward());
    }
  }

  Future<String> offered() async {
    await removals(3);
    return (await app.state()).offers.single.id;
  }

  /// The hints about offers and quiets among everything [action] sent.
  Future<List<Map<String, dynamic>>> told(
    Future<void> Function() action,
  ) async => [
    for (final hint in await hints.during(action))
      if (hint['entity'] == QuietHintWire.state) hint,
  ];

  // Each brings the viewer to the point just before the change and returns
  // the change itself, which says whether the server carried it out.
  final changes = <String, Future<Future<bool> Function()> Function()>{
    'the removal that leads to an offer': () async {
      await removals(2);
      final item = await app.forward();
      return () async => (await app.app.remove(
        as: quietViewer,
        beacon: item.beacon,
      )).applied;
    },
    'the removal that starts an automatic quiet': () async {
      await app.quietAutomatically(enabled: true);
      await removals(2);
      final item = await app.forward();
      return () async => (await app.app.remove(
        as: quietViewer,
        beacon: item.beacon,
      )).applied;
    },
    'Undo of the removal that led to an offer': () async {
      await removals(2);
      final decision = await app.remove(await app.forward());
      return () async =>
          (await app.app.undo(decision, as: quietViewer)).applied;
    },
    'Undo of the removal that started an automatic quiet': () async {
      await app.quietAutomatically(enabled: true);
      await removals(2);
      final decision = await app.remove(await app.forward());
      return () async =>
          (await app.app.undo(decision, as: quietViewer)).applied;
    },
    'accepting an offer': () async {
      final offer = await offered();
      return () async => (await api.accept(offer)).applied;
    },
    'declining an offer': () async {
      final offer = await offered();
      return () async => (await api.decline(offer)).applied;
    },
    'a manual quiet': () async =>
        () async => !(await api.quietManually(quietSender)).failed,
    'Undo of a manual quiet': () async {
      final change = await api.quieted(quietSender);
      return () async => (await api.undoManual(change)).applied;
    },
    '«Show as usual»': () async {
      await api.quieted(quietSender);
      return () async => (await api.showAsUsual(quietSender)).applied;
    },
  };

  /// [sent] names the viewer alone, says nothing about what changed, and
  /// arrives at both of the viewer's open sessions and nobody else's.
  Future<void> expectDeliveredToViewer(List<Map<String, dynamic>> sent) async {
    expect(sent, isNotEmpty, reason: 'nothing tells the viewer to read again');
    for (final hint in sent) {
      expect(hintedAccounts(hint), [quietViewer]);
      expect(hint.keys.toSet().difference(QuietHintWire.fields), isEmpty);
      expect(hint['id'], quietSender);
    }

    final sessions = QuietSessions();
    addTearDown(sessions.close);
    final first = await sessions.open(quietViewer);
    final second = await sessions.open(quietViewer);
    final others = [
      await sessions.open(quietSender),
      await sessions.open(quietAuthor),
    ];
    for (final hint in sent) {
      await sessions.deliver(hint);
    }
    final frames = [
      for (final hint in sent)
        QuietHintWire.frame(
          entity: QuietHintWire.state,
          id: quietSender,
          actor: hint['actor_user_id'] as String?,
        ),
    ];
    expect(first(), frames);
    expect(second(), frames, reason: "the viewer's other session");
    for (final received in others) {
      expect(received(), isEmpty);
    }
  }

  Future<void> expectViewerIsTold(Future<void> Function() change) async {
    final before = await app.state();
    await expectDeliveredToViewer(await told(change));

    // What that other session reads now is the new state.
    final after = await app.state();
    expect(after, isNot(before));
    final read = await api.read();
    expect(read.offers, after.offers);
    expect(
      [for (final q in read.quiets) (q.sender, q.kind, q.endsAt == null)],
      [for (final q in after.quiets) (q.sender, q.kind, q.endsAt == null)],
    );
  }

  group("The viewer's sessions, and only they, are told of", () {
    for (final MapEntry(key: name, value: prepare) in changes.entries) {
      test(name, () async {
        final change = await prepare();
        await expectViewerIsTold(
          () async => expect(await change(), isTrue, reason: name),
        );
      });
    }

    for (final (name, automatic) in [
      ('an accepted', false),
      ('an automatic', true),
    ]) {
      test('the end of $name quiet after 14 days', () async {
        await app.quietAutomatically(enabled: automatic);
        if (automatic) {
          await removals(3);
        } else {
          expect((await api.accept(await offered())).applied, isTrue);
        }
        expect((await api.read()).quiets, hasLength(1));
        await app.pass(_fortnight, itemsStayNew: true);

        final sent = await told(app.runScheduledWork);

        expect(sent, hasLength(1));
        await expectDeliveredToViewer(sent);
        final read = await api.read();
        expect(read.quiets, isEmpty);
        expect(read.offers, isEmpty);
        expect(
          (await storedQuietForwards(app.db)).toString(),
          isNot(contains('ends_at')),
          reason: 'the hint is about an end that is stored',
        );
      });
    }
  });

  group('Nobody is told, because nothing was stored, when the commit '
      'fails of', () {
    for (final MapEntry(key: name, value: prepare) in changes.entries) {
      test(name, () async {
        final change = await prepare();
        final before = await storedQuietForwards(app.db);

        await breakQuietForwards(app.db, atCommit: true);
        addTearDown(() => repairQuietForwards(app.db));
        expect(
          await told(() async => expect(await change(), isFalse)),
          isEmpty,
        );
        await repairQuietForwards(app.db);
        expect(await storedQuietForwards(app.db), before);

        expect(
          await told(() async => expect(await change(), isTrue)),
          isNotEmpty,
          reason: 'the same change, once it can be stored',
        );
      });
    }
  });

  group('Nobody is told of a call that changes nothing:', () {
    final calls = <String, Future<Future<QuietAnswer> Function()> Function()>{
      'an offer accepted again': () async {
        final offer = await offered();
        await api.accept(offer);
        return () => api.accept(offer);
      },
      'an offer declined again': () async {
        final offer = await offered();
        await api.decline(offer);
        return () => api.decline(offer);
      },
      'an offer accepted after automatic quiet took it': () async {
        final offer = await offered();
        await app.quietAutomatically(enabled: true);
        return () => api.accept(offer);
      },
      'an offer declined after automatic quiet took it': () async {
        final offer = await offered();
        await app.quietAutomatically(enabled: true);
        return () => api.decline(offer);
      },
      'a sender quieted by hand again': () async {
        await api.quieted(quietSender);
        return () => api.quietManually(quietSender);
      },
      'a manual quiet undone again': () async {
        final change = await api.quieted(quietSender);
        await api.undoManual(change);
        return () => api.undoManual(change);
      },
      '«Show as usual» for somebody who is not quiet': () async =>
          () => api.showAsUsual(quietSender),
      "the sender accepting the viewer's offer": () async {
        final offer = await offered();
        return () => api.accept(offer, as: quietSender);
      },
      "the sender declining the viewer's offer": () async {
        final offer = await offered();
        return () => api.decline(offer, as: quietSender);
      },
      "the sender undoing the viewer's quiet": () async {
        final change = await api.quieted(quietSender);
        return () => api.undoManual(change, as: quietSender);
      },
    };
    for (final MapEntry(key: name, value: prepare) in calls.entries) {
      test(name, () async {
        final call = await prepare();
        final before = await app.state();
        late QuietAnswer answer;
        final sent = await hints.during(() async => answer = await call());
        expect(answer.failed, isFalse, reason: '$answer');
        expect(sent, isEmpty);
        expect(await app.state(), before);
      });
    }
  });
}
