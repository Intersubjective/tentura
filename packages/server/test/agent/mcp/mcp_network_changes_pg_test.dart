@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'mcp_network_fixture.dart';

final actor = LifecycleActors();

void _noHistory(JsonObject result) {
  expect(
    jsonRows(result['unavailable']),
    unorderedEquals([
      for (final kind in ['trust_changes', 'people_count', 'people_removed'])
        {'kind': kind, 'reason': 'history_not_recorded'},
    ]),
  );
}

Future<void> main() => networkTests('network_changes', actor, (viewer) {
  test(
    'only direct joins in the half-open interval appear, newest first at their recorded times',
    () async {
      final me = viewer();
      DateTime day(int n) => DateTime.utc(2024, 5, n);
      final early = await me.invitee('Earlier', day(1));
      final first = await me.invitee('Start', day(2));
      final last = await me.invitee('Last', day(4));
      final end = await me.invitee('End', day(5));
      final grandchild = await me.mutual('Next generation');
      await me.joined(first, grandchild, day(3));
      final result = await me.network(
        changes,
        {'since': day(2).toIso8601String(), 'until': day(5).toIso8601String()},
        [early, end, grandchild],
      );
      expect(utc(result['from']), day(2));
      expect(utc(result['to']), day(5));
      expect(
        [
          for (final e in jsonRows(result['events']))
            (e['type'], e['personId'], utc(e['at'])),
        ],
        [('joined', last, day(4)), ('joined', first, day(2))],
      );
      _noHistory(result);
    },
  );
  for (final changeTrust in [false, true]) {
    test(
      'default upper bound is now and history is unavailable ${changeTrust ? 'after adding and withdrawing trust' : 'without any activity'}',
      () async {
        final me = viewer();
        final peer = await me.people.createUser('Trust only');
        final start = DateTime.utc(2024);
        if (changeTrust) {
          expect(await me.mutate('userSubscribe', 'objectId: "$peer"'), 1);
          expect(
            await me.mutate(
              'userUnsubscribe',
              'objectId: "$peer", confirmTrustLoss: true',
            ),
            0,
          );
        }
        final before = DateTime.timestamp();
        final result = await me.network(
          changes,
          {'since': start.toIso8601String()},
          [peer, 'Trust only'],
        );
        expect(utc(result['from']), start);
        expect(
          utc(result['to']).microsecondsSinceEpoch,
          allOf(
            greaterThanOrEqualTo(before.microsecondsSinceEpoch),
            lessThanOrEqualTo(DateTime.timestamp().microsecondsSinceEpoch),
          ),
        );
        expect(jsonRows(result['events']), isEmpty);
        _noHistory(result);
        final other = {...result}
          ..remove('from')
          ..remove('to');
        expect(jsonEncode(other), isNot(matches(RegExp(r'\d{4}-\d\d-\d\dT'))));
      },
    );
  }
  const start = '2024-01-01T00:00:00Z';
  for (final args in [
    {'since': 'yesterday'},
    {'since': start, 'until': 'not-a-time'},
    {'since': start, 'until': '2023-12-31T23:59:59Z'},
  ]) {
    test(
      'invalid change bounds $args return Invalid params without rows',
      () => viewer().invalid(changes, args),
    );
  }
});
