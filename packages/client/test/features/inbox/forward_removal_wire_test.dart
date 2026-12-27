// Removing a forward, «Not for me» and Undo from InboxCase through the real
// InboxRepository and link chain to HTTP, and the server's answer back.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/exception/generic_exception.dart';

import '../../support/forward_removal_contract.dart';
import 'forward_removal_wire_support.dart';

const _sam = (id: 'Usam000000001', name: 'Sam');
const _sofia = (id: 'Usofia0000001', name: 'Sofia');

/// The server's code for something the caller cannot act on.
const _notFound = 1002;

const _shown = 'Dshown00000001';

typedef _Operation = ({
  Future<RemovalOutcome> Function(RemovalClient client) ask,
  RemovalCall call,
  String about,
  bool identified,
  bool named,
});

final _operations = <String, _Operation>{
  'removal': (
    ask: (client) => client.remove(removedRequest),
    call: RemovalWire.remove,
    about: removedRequest,
    identified: true,
    named: true,
  ),
  'Not for me on an unanswered item': (
    ask: (client) => client.notForMe(removedRequest),
    call: RemovalWire.notForMe,
    about: removedRequest,
    identified: true,
    named: true,
  ),
  'Not for me on a removal': (
    ask: (client) => client.upgrade(_shown),
    call: RemovalWire.upgrade,
    about: _shown,
    identified: true,
    named: false,
  ),
  'Undo': (
    ask: (client) => client.undo(_shown),
    call: RemovalWire.undo,
    about: _shown,
    identified: false,
    named: false,
  ),
};

void main() {
  for (final MapEntry(
        key: name,
        value: (:ask, :call, :about, :identified, :named),
      )
      in _operations.entries) {
    group(name, () {
      test(
        'is asked of V2 by the signed-in viewer, naming only its item',
        () async {
          final server = RemovalServer();
          await server.run((remote) async {
            await ask(RemovalClient(remote));

            final request = server.asked.single;
            expect(request.operation, call.operation);
            expect(request.arguments, {call.argument: about});
            expect(request.path, endsWith('/api/v2/graphql'));
            expect(request.authorization, 'Bearer test-token');
            // Nothing travels beside the arguments, and no older write does.
            expect(server.sent.single.variables.values.nonNulls, [about]);
          });
        },
      );

      test('reports the decision and refreshes the lists once', () async {
        final server = RemovalServer()
          ..decisionId = 'Danswered00001'
          ..forwarders = const [_sam, _sofia];
        await server.run((remote) async {
          final client = RemovalClient(remote);
          var refreshes = 0;
          final listening = client.inbox.localMutations.listen(
            (_) => refreshes++,
          );
          addTearDown(listening.cancel);

          final outcome = await ask(client);
          await pumpEventQueue();

          expect(outcome.applied, isTrue);
          if (identified) expect(outcome.decisionId, 'Danswered00001');
          if (named) {
            expect(outcome.forwarders, unorderedEquals([_sam, _sofia]));
          }
          expect(refreshes, 1);
        });
      });

      test('tells a request that no longer applies from a done one', () async {
        final server = RemovalServer()..applied = false;
        await server.run((remote) async {
          final outcome = await ask(RemovalClient(remote));
          expect(outcome.applied, isFalse);
        });
      });

      test('fails when the server refuses, without a refresh', () async {
        final server = RemovalServer()..refusal = _notFound;
        await server.run((remote) async {
          final client = RemovalClient(remote);
          var refreshes = 0;
          final listening = client.inbox.localMutations.listen(
            (_) => refreshes++,
          );
          addTearDown(listening.cancel);

          await expectLater(
            ask(client),
            throwsA(
              isA<RemoteApiException>().having(
                (e) => e.code,
                'server code',
                '$_notFound',
              ),
            ),
          );
          await pumpEventQueue();

          expect(server.sent, hasLength(1));
          expect(refreshes, 0);
        });
      });
    });
  }
}
