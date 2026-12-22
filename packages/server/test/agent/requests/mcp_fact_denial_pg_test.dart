@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_fact_fixture.dart';
import 'mcp_plan_fixture.dart' show expectInvalidPage;

// A client error, JSON-RPC error or tool refusal denies access. A server
// failure is not evidence that the permission check worked.
bool _denied(http.Response reply) {
  if (reply.statusCode >= 400 && reply.statusCode < 500) return true;
  expect(reply.statusCode, inInclusiveRange(200, 299));
  final envelope = jsonDecode(reply.body) as JsonObject;
  if (envelope['error'] case {'code': int()}) {
    expect(envelope, isNot(contains('result')));
    return true;
  }
  if (envelope['result'] case {'isError': true}) {
    refused(reply);
    return true;
  }
  return false;
}

Future<String> _cursor(KnowledgeViewer who, JsonObject args) async {
  final page = await who.read(factRevisions, {...args, 'limit': 1});
  expect(page['items'], hasLength(1));
  expect(page['nextCursor'], isNotEmpty);
  return page['nextCursor']! as String;
}

Future<void> main() => registerGrantTests('fact_denials', (fixture) {
  for (final tool in [factGet, factRevisions, factOrigin]) {
    test(
      '$tool refuses a private fact substituted into a readable Request exactly like an unknown fact',
      () async {
        final api = fixture();
        final room = await FactRoom.create(api);
        final who = await factReader(api, room.author);
        final local = await room.pin('Public map');
        final secret = await FactRoom.create(api);
        final hidden = await secret.pin('Private address');
        await secret.edit(hidden, 'Private revision');
        final swapped = await who.call(tool, target(room.id, hidden));
        final unknown = await who.call(
          tool,
          target(room.id, missingFact(hidden)),
        );
        refused(swapped);
        expect(swapped.bodyBytes, unknown.bodyBytes);
        absent(swapped.body, [
          secret.id,
          secret.author,
          hidden,
          'Private',
          'revisionSeq',
          'copiedRevisionSeq',
        ]);
        readToolOutput(await who.call(tool, target(room.id, local)));
      },
    );
  }

  test(
    'a recipient can see a public fact but cannot distinguish its history from a missing fact',
    () async {
      final room = await FactRoom.create(fixture());
      final who = await factReader(fixture(), await room.invite(member: false));
      final fact = await room.pin('Old private version');
      await room.edit(fact, 'Public version');
      expect((await room.appList(who)).single['id'], fact);
      final response = await who.call(factRevisions, target(room.id, fact));
      refused(response);
      expect(
        response.bodyBytes,
        (await who.call(
          factRevisions,
          target(room.id, missingFact(fact)),
        )).bodyBytes,
      );
      absent(response.body, [
        fact,
        'Old private version',
        'Public version',
        'revisionSeq',
      ]);
    },
  );

  test(
    'history cursors reject a different fact, different grant and tampering',
    () async {
      final room = await FactRoom.create(fixture());
      final who = await factReader(fixture(), room.author);
      final second = await factReader(fixture(), room.author, discussion: true);
      expect(second.grant, isNot(who.grant));
      final one = await room.pin('Old orchard');
      await room.edit(one, 'New orchard');
      final two = await room.pin('Other orchard');
      final args = target(room.id, one);
      final cursor = await _cursor(who, args);
      final page = {...args, 'limit': 1, 'cursor': cursor};
      final altered =
          '${cursor.startsWith('A') ? 'B' : 'A'}${cursor.substring(1)}';
      expectInvalidPage(
        await who.call(factRevisions, {...page, 'fact_id': two}),
      );
      expectInvalidPage(await second.call(factRevisions, page));
      expectInvalidPage(
        await who.call(factRevisions, {...page, 'cursor': altered}),
      );
      expect((await who.read(factRevisions, page))['items'], hasLength(1));
    },
  );

  for (final block in [false, true]) {
    test(
      '${block ? 'Blocking' : 'Removing'} a member immediately closes private reads, including issued history pages',
      () async {
        final api = fixture();
        final offer = await AdmissionOffer.create(api, admitted: true);
        final room = FactRoom(api, offer.id, offer.author);
        final who = await factReader(api, offer.helper);
        final fact = await room.pin('Orchard key', visibility: 1);
        await room.edit(fact, 'Orchard directions');
        final args = target(room.id, fact);
        final cursor = await _cursor(who, args);
        for (final tool in [factsList, factGet, factSearch]) {
          final reply = await who.call(tool, factArgs(tool, room.id, fact));
          readToolOutput(reply);
          expect(reply.body, contains(fact));
        }
        if (block) {
          await TrustPeoplePgFixture(api, room.author).seedBlock(who.id);
        } else {
          await getIt<CoordinationCase>().removeFromRoom(
            beaconId: room.id,
            offerUserId: who.id,
            actorUserId: room.author,
            reason: 'Volunteer has left the team.',
          );
        }
        for (final next in [null, cursor]) {
          final reply = await who.call(factRevisions, {
            ...args,
            'limit': 1,
            'cursor': ?next,
          });
          refused(reply);
          absent(reply.body, [fact, 'Orchard']);
        }
        for (final tool in [factsList, factGet, factSearch]) {
          final reply = await who.call(tool, factArgs(tool, room.id, fact));
          absent(reply.body, [fact, 'Orchard']);
          if (_denied(reply)) continue;
          final result = readToolOutput(reply);
          if (tool == factGet) {
            expect(
              result,
              anyOf(
                isEmpty,
                containsPair('fact', isNull),
                containsPair('items', isEmpty),
              ),
            );
          } else {
            expect(jsonRows(result['items']), isEmpty);
          }
        }
      },
    );
  }

  test(
    'revocation ends every previously successful fact read under the same token',
    () async {
      final api = fixture();
      final room = await FactRoom.create(api, owner: grantOwner);
      final fact = await room.pin('Orchard directions');
      final who = await factReader(api, room.author);
      for (final tool in factTools) {
        await who.read(tool, factArgs(tool, room.id, fact));
      }
      await api.expectMutationSuccess(
        who.jwt,
        revokeGrant(who.grant),
        'agentGrantRevoke',
      );
      for (final tool in factTools) {
        final reply = await who.call(tool, factArgs(tool, room.id, fact));
        expect(_denied(reply), isTrue, reason: tool);
        absent(reply.body, [fact, 'Orchard']);
      }
    },
  );

  test(
    'fact and revision bodies are untrusted plain text with HTML tags removed',
    () async {
      final room = await FactRoom.create(fixture());
      final who = await factReader(fixture(), room.author);
      final fact = await room.pin('<b>Orchard</b> gate');
      await room.edit(fact, '<i>Orchard</i> map');
      for (final tool in [factGet, factsList, factRevisions, factSearch]) {
        final reply = await who.call(tool, factArgs(tool, room.id, fact));
        final output = readToolOutput(reply);
        absent(reply.body, ['<b>', '</b>', '<i>', '</i>']);
        final rows = tool == factGet ? [output] : jsonRows(output['items']);
        final texts = rows
            .where((r) => tool != factRevisions || r['entry'] == 'revision')
            .map((r) => r['factText']);
        expect(texts, [
          readText('Orchard map'),
          if (tool == factRevisions) readText('Orchard gate'),
        ]);
      }
    },
  );
});
