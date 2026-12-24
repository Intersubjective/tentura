@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:test/test.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await McpPgFixture.register('invitations', (fixture) {
    test(
      'organizers can list accepted invitations alongside pending links',
      () async {
        final owner = await actor(fixture(), 'Organizer');
        final guest = await actor(fixture(), 'Guest', allScopes: true);
        final accepted = (await owner.appInvite())['id']! as String;
        await guest.apply(invitationAccept, 'accept-link', {'id': accepted});
        final pending = (await owner.appInvite())['id']! as String;
        final listed = await owner.read(invitationsList);
        final rows = [
          ...jsonRows(listed['invitations']),
          if (listed['accepted'] != null) ...jsonRows(listed['accepted']),
        ];
        expect(
          rows.map((row) => row['id']),
          unorderedEquals([accepted, pending]),
        );
        final redeemed = rows.singleWhere((row) => row['id'] == accepted);
        expect(redeemed['invited_id'], guest.id);
        expect(redeemed['accepted_at'], isNotEmpty);
      },
    );

    test(
      'ordinary invitation edits, expiry and deletion agree across both app reads and MCP',
      () async {
        final owner = await actor(fixture(), 'Organizer');
        final hasura = await startKnowledgeHasura(fixture());
        final listDocument = File(
          '../client/lib/features/invitation/data/gql/invitations_fetch_by_user_id.graphql',
        ).readAsStringSync();

        Future<JsonObject> appList() async {
          final cutoff = clock
              .now()
              .toUtc()
              .subtract(invitationTtl)
              .toIso8601String();
          return hasura(
            owner,
            listDocument,
            variables: {'created_at_gt': cutoff},
          );
        }

        expect((await appList())['pending'], isEmpty);
        const args = {'addressee_name': 'Market helper'};
        final created = await owner.apply(invitationCreate, 'new-helper', args);
        final id = created['id']! as String;
        final replay = await owner.apply(invitationCreate, 'new-helper', args);
        expect(replay['id'], id);
        expect(
          await owner.sql(
            'SELECT id FROM public.invitation WHERE user_id = @owner',
            {'owner': owner.id},
          ),
          [
            {'id': id},
          ],
        );
        Future<void> check(String? name) async {
          final ttl = await owner.graph(
            'invitationTtlHours',
            'invitationTtlHours',
          );
          expect(ttl, invitationTtl.inHours);
          final app = await appList();
          expect(app['pending_count'], {
            'aggregate': {'count': name == null ? 0 : 1},
          });
          expect(app['accepted'], isEmpty);
          final listed = await owner.read(invitationsList);
          if (name == null) {
            expect(app['pending'], isEmpty);
            expect(listed['invitations'], isEmpty);
            expect(
              refusal(await owner.call(invitationGet, {'id': id}))['code'],
              'not_found',
            );
            await _notFound(owner, id);
            return;
          }
          final row = jsonRows(app['pending']).single;
          expect(row['id'], id);
          expect(row['addressee_name'], name);
          final byId =
              (await owner.graph(
                    'invitationById',
                    'invitationById(id: "$id") { id addressee_name created_at }',
                  ))!
                  as JsonObject;
          expect(byId['id'], id);
          expect(byId['addressee_name'], name);
          final start = DateTime.parse(row['created_at']! as String).toUtc();
          expect(DateTime.parse(byId['created_at']! as String).toUtc(), start);
          for (final item in [
            await owner.read(invitationGet, {'id': id}),
            jsonRows(listed['invitations']).single,
          ]) {
            expect(item['id'], id);
            expect(item['addressee_name'], readText(name, by: 'self'));
            expect(
              DateTime.parse(item['created_at']! as String).toUtc(),
              start,
            );
            expect(
              DateTime.parse(item['expires_at']! as String).toUtc(),
              start.add(invitationTtl),
            );
          }
        }

        await check('Market helper');
        await owner.apply(invitationUpdate, 'rename', {
          'id': id,
          'addressee_name': 'Seed collector',
        });
        await check('Seed collector');
        await owner.mutate(
          'invitationUpdate',
          'id: "$id", addresseeName: "From phone"',
          '{ id }',
        );
        await check('From phone');
        await owner.apply(invitationDelete, 'cancel', {'id': id});
        await check(null);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: noHasura,
    );

    test(
      'an ordinary code expires on the server clock even when its row still exists',
      () async {
        final owner = await actor(fixture(), 'Organizer');
        final invite = await owner.appInvite();
        final id = invite['id']! as String;
        expect((await owner.read(invitationGet, {'id': id}))['id'], id);
        await pastExpiry(
          DateTime.parse(invite['created_at']! as String),
          () async {
            expect(
              refusal(await owner.call(invitationGet, {'id': id}))['code'],
              'expired',
            );
            await _notFound(owner, id);
            expect((await owner.read(invitationsList))['invitations'], isEmpty);
            expect(
              await owner.sql(
                'SELECT id FROM public.invitation WHERE id = @id',
                {
                  'id': id,
                },
              ),
              [
                {'id': id},
              ],
            );
          },
        );
      },
    );
  });
}

Future<void> _notFound(KnowledgeViewer owner, String id) async {
  final response = await owner.mcp.graphqlBody(
    await owner.mcp.humanJwt(user: owner.id),
    '{ invitationById(id: "$id") { id } }',
  );
  expect(response['errors'], [containsPair('message', contains('not found'))]);
  expect((response['data'] as JsonObject?)?['invitationById'], isNull);
}
