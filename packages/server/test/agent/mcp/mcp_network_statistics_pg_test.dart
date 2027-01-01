@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_network_fixture.dart';
import 'mcp_people_read_pg_fixture.dart' show peopleListTool;

final actor = LifecycleActors();

Future<void> main() => networkTests('network_statistics', actor, (viewer) {
  test(
    'statistics count only listed accounts and reflect trust withdrawn through the app',
    () async {
      final me = viewer();
      final a = await me.mutual('Alice');
      final b = await me.mutual('Bob');
      await me.people.createPhantom(me.id, 'Private contact');
      await me.people.voteFor(
        await me.people.createUser('Incoming only'),
        me.id,
      );
      final alice = await KnowledgeViewer.create(me.mcp, a);
      await alice.mutual('Another connection');
      Future<void Function()> capture(int mutual) async {
        final accounts = <String>[];
        String? cursor;
        do {
          final page = await me.read(peopleListTool, {
            'kind': 'user',
            'limit': 1,
            'cursor': ?cursor,
          });
          expect(page['people'], hasLength(1));
          accounts.addAll(ids(page['people']));
          expect(accounts.length, lessThanOrEqualTo(2));
          cursor = page['nextCursor'] as String?;
        } while (cursor != null);
        expect(accounts, unorderedEquals([a, b]));
        final before = DateTime.timestamp();
        final response = await me.networkCall(statistics);
        final after = DateTime.timestamp();
        return () {
          final result = networkOutput(statistics, response);
          expect(
            utc(result['asOf']).microsecondsSinceEpoch,
            allOf(
              greaterThanOrEqualTo(before.microsecondsSinceEpoch),
              lessThanOrEqualTo(after.microsecondsSinceEpoch),
            ),
          );
          for (final field in {
            'people': accounts.length,
            'trustedByMe': 2,
            'trustsMe': mutual,
            'mutualTrust': mutual,
            'joinedByMyInvitation': 0,
          }.entries) {
            expect(
              result[field.key],
              allOf(isA<int>(), equals(field.value)),
              reason: field.key,
            );
          }
        };
      }

      final before = await capture(2);
      expect(
        await alice.mutate(
          'userUnsubscribe',
          'objectId: "${me.id}", confirmTrustLoss: true',
        ),
        0,
      );
      final after = await capture(1);
      before();
      after();
    },
  );
  test(
    'direct invitation joins exclude later generations and unrelated trusted people',
    () async {
      final me = viewer();
      final parent = await me.invitee('Direct invitee', DateTime.utc(2022));
      final grandchild = await me.mutual('Second generation');
      await me.joined(parent, grandchild, DateTime.utc(2023));
      await me.mutual('Unrelated friend');
      final result = await me.network(statistics);
      for (final field in [
        'people',
        'trustedByMe',
        'trustsMe',
        'mutualTrust',
      ]) {
        expect(result[field], 3, reason: field);
      }
      expect(result['joinedByMyInvitation'], allOf(isA<int>(), equals(1)));
    },
  );
});
