@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_reconcile_fixture.dart';

/// Every answered forward leaves an outcome row carrying its own ×: watched and
/// rejected ones as well as tombstones (docs/features/request-attention.md §7).
/// Only `needsMe`, still awaiting a decision, is never swept.
final _answered = statuses.skip(1).toList();

Future<List<String>> _outcomes(KnowledgeViewer v) async => [
  for (final status in _answered)
    (await v.forwarded(status: statuses.indexOf(status))).id,
];

Future<void> main() => registerGrantTests('activity_sweeps', (fixture) {
  for (final outcomes in [true, false]) {
    test(
      'dismiss all covers more than one batch and preserves unanswered forwards and obligations (outcomes: $outcomes)',
      () async {
        // What the app itself sweeps for a person with the same cards.
        final peer = await actor(
          fixture(),
          await PeopleReadPgFixture(fixture()).createUser('Neighbour'),
        );
        await peer.forwarded();
        final peerCards = await _outcomes(peer);
        final app =
            (await peer.mutate(
                  'attentionDismissAll',
                  'attentionDismissAll(operationId:"${generateId('O')}",includeOutcomes:$outcomes){ appliedOutcomeBeaconIds }',
                ))!
                as JsonObject;
        expect(
          app['appliedOutcomeBeaconIds'],
          outcomes ? unorderedEquals(peerCards) : isEmpty,
        );

        final o = await AdmissionOffer.create(fixture());
        final v = await actor(fixture(), o.author);
        final unanswered = await v.forwarded();
        final waiting = await v.inboxRow(unanswered.id);
        expect(waiting['status'], 'needsMe');
        final ids = await v.infos(unanswered.id, count: 211);
        final cards = await _outcomes(v);
        final live = await v.event(o.id, 'help_offer_submitted');
        final result = await v.apply(dismiss, {'include_outcomes': outcomes});
        expect(result['status'], 'complete');
        expect(result['appliedReceiptIds'], unorderedEquals(ids));
        expect(
          result['appliedOutcomeBeaconIds'],
          outcomes ? unorderedEquals(cards) : isEmpty,
        );
        expect(await v.inboxRow(unanswered.id), waiting);
        expect((await v.receipt(o.id, live))['clearedAt'], isNull);
        expect(await v.outstanding(o.id), contains('helpOfferSubmitted'));
        expect(await v.clearedIds(unanswered.id), unorderedEquals(ids));
        for (final room in cards) {
          expect(
            (await v.inboxRow(room))['tombstoneDismissedAt'],
            outcomes ? isNotNull : isNull,
          );
        }
      },
    );
  }
  for (final skip in [false, true]) {
    test(
      'resuming a bounded sweep excludes late arrivals and reports competing clears (skip: $skip)',
      () async {
        final v = await actor(
          fixture(),
          (await FactRoom.create(fixture())).author,
        );
        final room = await v.forwarded();
        final ids = await v.infos(room.id, count: 210);
        final first = await v.apply(dismiss, {'max_batches': 1});
        expect(first['status'], 'partial');
        expect(first['pendingCount'], greaterThan(0));
        final applied = await v.clearedIds(room.id);
        expect(applied, isNotEmpty);
        expect(first['pendingCount'], ids.length - applied.length);
        final late = await v.info(room.id);
        final other = ids.firstWhere((id) => !applied.contains(id));
        if (skip) {
          await v.appClear(await v.appCapture(room.id, only: other));
        }
        final finalPage = await v.apply(dismiss, {
          'sweep_id': first['operationId'],
        });
        expect(finalPage['pendingCount'], 0);
        expect(finalPage['status'], skip ? 'partial' : 'complete');
        expect(
          finalPage['appliedReceiptIds'],
          unorderedEquals(ids.where((id) => !skip || id != other)),
        );
        final skipped = jsonRows(finalPage['skipped']);
        expect(skipped.map((r) => r['id']), [if (skip) other]);
        for (final member in skipped) {
          expect(
            member['reason'],
            isA<String>().having((s) => s.trim(), 'explanation', isNotEmpty),
          );
        }
        expect(await v.clearedIds(room.id), unorderedEquals(ids));
        expect(
          (await v.allHistory(
            room.id,
          )).singleWhere((r) => r['id'] == late)['clearedAt'],
          isNull,
        );
      },
    );
  }
  for (final tool in [clear, dismiss]) {
    test(
      'undo restores the exact receipt and outcome set of $tool within 30 seconds',
      () async {
        final v = await actor(
          fixture(),
          (await FactRoom.create(fixture())).author,
        );
        final room = await v.forwarded(status: statuses.indexOf('rejected'));
        final id = await v.info(room.id);
        final started = DateTime.now();
        final result = tool == clear
            ? await v.apply(clear, clearArgs(await v.appCapture(room.id)))
            : await v.apply(dismiss);
        final answered = DateTime.now();
        expect(result['appliedReceiptIds'], [id]);
        expect(result['undoToken'], isNotEmpty);
        final deadline = DateTime.parse(result['undoDeadline']! as String);
        expect(
          deadline.difference(started),
          greaterThan(const Duration(seconds: 29)),
        );
        expect(
          deadline.difference(answered),
          lessThan(const Duration(seconds: 31)),
        );
        expect(await v.clearedIds(room.id), [id]);
        if (tool == dismiss) {
          expect(
            (await v.inboxRow(room.id))['tombstoneDismissedAt'],
            isNotNull,
          );
        }
        final restored = await v.apply(undo, undoArgs(result));
        expect(restored['restoredReceiptIds'], [id]);
        expect(restored['restoredOutcomeBeaconIds'], [
          if (tool == dismiss) room.id,
        ]);
        expect(await v.clearedIds(room.id), isEmpty);
        expect(
          (await v.inboxRow(room.id))['tombstoneDismissedAt'],
          isNull,
        );
      },
    );
  }
  test(
    'undo hides unknown and foreign operations and honors stored expiry',
    () async {
      final room = await FactRoom.create(fixture());
      final v = await actor(fixture(), room.author);
      final member = await actor(fixture(), await room.invite());
      await v.info(room.id);
      final op = await v.appClear(await v.appCapture(room.id));
      final before = await v.allHistory(room.id);
      expect(before.where((r) => r['clearedAt'] != null), hasLength(1));
      expect((await member.apply(undo, undoArgs(op)))['refusal'], 'not_found');
      expect(
        (await v.apply(undo, {
          ...undoArgs(op),
          'target_operation_id': generateId('O'),
        }))['refusal'],
        'not_found',
      );
      await expireUndo(fixture(), op['operationId']);
      expect((await v.apply(undo, undoArgs(op)))['refusal'], 'expired');
      expect(await v.allHistory(room.id), before);
    },
  );
  test('undo skips a receipt cleared again by another operation', () async {
    final room = await FactRoom.create(fixture());
    final v = await actor(fixture(), room.author);
    final id = await v.info(room.id);
    final first = await v.appClear(await v.appCapture(room.id));
    expect(
      await v.mutate('attentionMarkUnread', 'attentionMarkUnread(ids:["$id"])'),
      1,
    );
    final second = await v.appClear(await v.appCapture(room.id));
    expect(second['appliedReceiptIds'], [id]);
    final result = await v.apply(undo, undoArgs(first));
    expect(result['restoredReceiptIds'], isEmpty);
    final skipped = jsonRows(result['skipped']).single;
    expect(skipped['id'], id);
    expect(skipped['reason'], 'cleared_by_another_operation');
    expect(await v.clearedIds(room.id), [id]);
  });
});
