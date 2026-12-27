// Quiet forwards in the client: the repository of the production DI graph,
// over the real link chain to HTTP and back, and the realtime hints that make
// it say "read again".

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/exception/generic_exception.dart';

import '../../support/quiet_forwards_client.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';

const _sam = 'Usam000000001';
const _sofia = 'Usofia0000001';
const _max = 'Umax000000001';

/// The server's code for something the caller cannot act on.
const _notFound = 1002;

final _operations =
    <QuietCall, (String?, Future<Object?> Function(QuietClient))>{
      QuietWire.read: (null, (client) => client.fetch()),
      QuietWire.accept: ('offer-1', (client) => client.accept('offer-1')),
      QuietWire.decline: ('offer-2', (client) => client.decline('offer-2')),
      QuietWire.quietManually: (_sam, (client) => client.quietManually(_sam)),
      QuietWire.undoManual: (
        'change-9',
        (client) => client.undoManual('change-9'),
      ),
      QuietWire.showAsUsual: (_sofia, (client) => client.showAsUsual(_sofia)),
    };

/// Runs [body] in the signed-in app with the quiet-forwards repository.
void _quietTest(
  String description,
  Future<void> Function(
    StatementApp app,
    QuietPeer peer,
    QuietClient client,
  )
  body,
) => statementTest(description, (tester, app) async {
  final peer = QuietPeer(app);
  final client = (await app.valueOf(() async => QuietClient()))! as QuietClient;
  await body(app, peer, client);
});

void main() {
  for (final MapEntry(key: call, value: (about, ask)) in _operations.entries) {
    _quietTest('${call.operation} is asked of V2 once by the signed-in viewer, '
        'naming only its subject', (app, peer, client) async {
      peer.quiet = QuietPeer.quietRow(
        _sam,
        QuietWire.request,
        QuietWire.accepted,
        '2027-01-09T10:00:00.000Z',
      );
      await app.valueOf(() => ask(client));

      final asked = peer.asked.single;
      expect(asked.operation, call.operation);
      expect(asked.path, endsWith('/api/v2/graphql'));
      expect(asked.arguments, {?call.argument: ?about});
      expect(asked.authorization, 'Bearer token-${accountA.id}');
    });

    _quietTest('${call.operation} refused by the server is an error for the '
        'caller, not an empty answer', (app, peer, client) async {
      peer.refusal = _notFound;
      expect(
        await app.failureOf(() => ask(client)),
        isA<RemoteApiException>().having(
          (e) => e.code,
          'server code',
          '$_notFound',
        ),
      );
      expect(peer.asked, hasLength(1));
    });
  }

  _quietTest('offers and quiets of every kind and source arrive as the '
      'server tells them', (app, peer, client) async {
    peer
      ..offers = [
        QuietPeer.offerRow('offer-1', _sam, QuietWire.request),
        QuietPeer.offerRow('offer-2', _sofia, QuietWire.post),
      ]
      ..quiets = [
        QuietPeer.quietRow(
          _sam,
          QuietWire.post,
          QuietWire.automatic,
          '2027-01-09T10:00:00.000Z',
        ),
        QuietPeer.quietRow(
          _sofia,
          QuietWire.request,
          QuietWire.accepted,
          '2027-01-08T23:30:15.250Z',
        ),
        QuietPeer.quietRow(_max, null, QuietWire.manual, null),
      ];

    late List<KnownOffer> offers;
    late List<KnownQuiet> quiets;
    await app.valueOf(() async {
      (:offers, :quiets) = await client.fetch();
      return null;
    });

    expect(offers, [
      (id: 'offer-1', sender: _sam, kind: BeaconKind.request),
      (id: 'offer-2', sender: _sofia, kind: BeaconKind.post),
    ]);
    expect(quiets, [
      (
        sender: _sam,
        kind: BeaconKind.post,
        source: QuietWire.automatic,
        endsAt: DateTime.utc(2027, 1, 9, 10),
      ),
      (
        sender: _sofia,
        kind: BeaconKind.request,
        source: QuietWire.accepted,
        endsAt: DateTime.utc(2027, 1, 8, 23, 30, 15, 250),
      ),
      for (final kind in BeaconKind.values)
        (sender: _max, kind: kind, source: QuietWire.manual, endsAt: null),
    ]);
  });

  _quietTest('reading again asks the server again, down to nothing pending or '
      'quiet', (app, peer, client) async {
    peer.offers = [QuietPeer.offerRow('offer-1', _sam, QuietWire.request)];
    Future<(int, int)> counts() async =>
        (await app.valueOf(() async {
              final state = await client.fetch();
              return (state.offers.length, state.quiets.length);
            }))!
            as (int, int);
    expect(await counts(), (1, 0));
    peer.offers = const [];
    expect(await counts(), (0, 0));
    expect(peer.asked, hasLength(2));
  });

  _quietTest('an accepted offer answers with its quiet, one that is no longer '
      'open does not', (app, peer, client) async {
    peer.quiet = QuietPeer.quietRow(
      _sam,
      QuietWire.request,
      QuietWire.accepted,
      '2027-01-09T10:00:00.000Z',
    );
    expect(await app.valueOf(() => client.accept('offer-1')), (
      sender: _sam,
      kind: BeaconKind.request,
      source: QuietWire.accepted,
      endsAt: DateTime.utc(2027, 1, 9, 10),
    ));

    peer
      ..applied = false
      ..quiet = null;
    expect(await app.valueOf(() => client.accept('offer-1')), isNull);
  });

  _quietTest('declining tells a declined offer from one that is no longer '
      'open', (app, peer, client) async {
    expect(await app.valueOf(() => client.decline('offer-1')), isTrue);
    peer.applied = false;
    expect(await app.valueOf(() => client.decline('offer-1')), isFalse);
  });

  _quietTest('a manual quiet answers with what its Undo needs, and Undo tells '
      'whether anything was undone', (app, peer, client) async {
    peer.changeId = 'change-7';
    final change = await app.valueOf(() => client.quietManually(_sam));
    expect(change, 'change-7');

    expect(
      await app.valueOf(() => client.undoManual(change! as String)),
      isTrue,
    );
    expect(peer.asked.last.arguments, {
      QuietWire.undoManual.argument: 'change-7',
    });
    peer.applied = false;
    expect(
      await app.valueOf(() => client.undoManual(change! as String)),
      isFalse,
    );
  });

  for (final (name, entity, id) in [
    ('offers and quiets', QuietHintWire.state, _sam),
    ('quiet automatically', QuietHintWire.preference, accountA.id),
  ]) {
    for (final actor in [null, accountA.id]) {
      _quietTest("the server's hint about $name, sent "
          '${actor == null ? 'by scheduled work' : 'after an own change'}, '
          'says to read again', (app, peer, client) async {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final service = InvalidationService.forTesting(socket.stream);
        final relay = service.entityChanges.listen(app.realtime.emitChange);
        var fired = 0;
        final listening = client.changes.listen((_) => fired++);
        await app.settle(rounds: 3);
        fired = 0;

        socket.add(
          QuietHintWire.frame(entity: entity, id: id, actor: actor),
        );
        await app.until('the repository says to read again', () => fired > 0);

        await app.run(() async {
          await listening.cancel();
          await relay.cancel();
          await service.dispose();
          await socket.close();
          return null;
        });
      });
    }
  }
}
