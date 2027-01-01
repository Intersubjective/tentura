@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/forward_candidate_context.dart';
import 'package:tentura_server/domain/entity/gql_public/forward_reach_record.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidate_context_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidates_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/contact_resolution_fixture.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../../../client/test/support/forward_removal_contract.dart';
import '../budget/agent_budget_pg_fixture.dart' show AgentBudgetPgFixture;
import '../grants/agent_grants_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_confirmation_pg_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_refusal_fixture.dart';
import 'mcp_transport_fixture.dart';

const _candidates = 'tentura_request_forward_candidates';
const _share = 'tentura_request_share';
const _context = 'gardening';

List<JsonObject> _rows(http.Response response) {
  final output = readToolOutput(response);
  return jsonRows(output['candidates'] ?? output['items']);
}

Iterable<Object?> _ids(http.Response response) =>
    _rows(response).map((row) => row['id']);

Iterable<Object?> _candidateIds(JsonObject output) =>
    jsonRows(output['candidates'] ?? output['items']).map((row) => row['id']);

void _noScores(Object? value) {
  if (value is List<Object?>) {
    value.forEach(_noScores);
  } else if (value is JsonObject) {
    for (final entry in value.entries) {
      expect(
        entry.key,
        isNot(
          matches(
            RegExp(
              r'score|merit_?rank|weight|(^|_|forward|reverse)mr(_|$)',
              caseSensitive: false,
            ),
          ),
        ),
      );
      _noScores(entry.value);
    }
  }
}

Future<void> main() async {
  await _candidateContextReads();
  await _recipientChoices();
}

Future<void> _recipientChoices() => registerGrantTests('forward_choices', (
  fixture,
) {
  group('Request recipient selection', () {
    late McpPgFixture api;
    late PeopleReadPgFixture people;
    late ForwardShare request;
    late RequestPgFixture writer;
    late String token;

    // The disposable MCP database has no external MeritRank service. Feed
    // its SQL boundary only; the real visibility, block, reach and path
    // projections still run. Only the Request's context has a scored peer.
    setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());

    setUp(() async {
      api = fixture();
      // The OAuth harness resets grants, not the fixed owner's network.
      // Keep old recipient lists from crowding the next preview.
      await api.oauth.query(
        'DELETE FROM public.vote_user WHERE subject = @owner OR object = @owner',
        {'owner': grantOwner},
      );
      await api.oauth.query('DELETE FROM public.user_trust_edge');
      await api.oauth.query('DELETE FROM test_scores');
      people = PeopleReadPgFixture(api);
      request = await ForwardShare.create(api);
      await api.oauth.query(
        'UPDATE public.beacon SET context = @context WHERE id = @id',
        {'context': _context, 'id': request.id},
      );
      final tokens = await api.issueGrant(
        scopes: [readScope, ...requestScopes],
      );
      token = tokens.access;
      final grant = (id: await api.grantId(tokens), token: token);
      final privacy = ConfirmationPgFixture(api.oauth);
      await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
      writer = RequestPgFixture(privacy, grant, grantOwner);
    });

    Future<List<JsonObject>> tools() async =>
        listedMcpTools(await listMcpTools(api.probe, token));

    // Pair reads with the share writer clock. Uncoupled wall time on preview
    // and ConfirmationPgFixture clock on share can straddle a UTC minute;
    // checkBurst then refuses the write as rate_limited.
    Future<http.Response> readCandidates(
      String tool,
      Map<String, Object?> arguments,
    ) {
      final instant = writer.privacy.now;
      return withClock(
        Clock.fixed(instant),
        () => callPeopleReadTool(api, token, tool, arguments),
      );
    }

    Future<http.Response> preview([String? requestId]) => readCandidates(
      _candidates,
      {'request_id': requestId ?? request.id},
    );

    Future<http.Response> send(List<String> recipients, {String? requestId}) =>
        writer.call(_share, 'approved-recipients', {
          'request_id': requestId ?? request.id,
          'recipients': recipients,
        });

    Future<List<Object?>> edges() async => [
      for (final row in await api.oauth.query(
        'SELECT recipient_id FROM public.beacon_forward_edge WHERE beacon_id = @id',
        {'id': request.id},
      ))
        row.single,
    ];

    Future<String> mutual(String name) async {
      final id = await people.createUser(name);
      await people.voteFor(grantOwner, id);
      await people.voteFor(id, grantOwner);
      return id;
    }

    Future<void> connect(String from, String to) => api.oauth.query(
      '''
INSERT INTO public.user_trust_edge (subject, object, trust_w, target_w)
VALUES (@from, @to, 1, 1)
''',
      {'from': from, 'to': to},
    );

    Future<void> workTogether(String peer) async {
      final other = await people.createRequest(grantOwner, 'Tend the orchard');
      await api.oauth.query(
        '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@other, @peer, 2, 0, 3)
''',
        {'other': other, 'peer': peer},
      );
    }

    Future<void> block(String from, String to) => getIt<UserBlockCase>().block(
      blockerId: from,
      blockedId: to,
      cascadeMode: 0,
      confirmTrustLoss: true,
    );

    Future<List<String>> domainIds() async => [
      for (final user in await getIt<ForwardCandidatesCase>().fetch(
        viewerId: grantOwner,
        context: _context,
      ))
        user.id,
    ];

    test(
      'tools/list offers a scoped read alongside the frozen share schemas',
      () async {
        final live = {for (final tool in await tools()) tool['name']: tool};
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as JsonObject;
        final frozen =
            (snapshot['tools']! as JsonObject)[_share]! as JsonObject;
        for (final key in ['inputSchema', 'outputSchema']) {
          expect(live[_share]![key], frozen[key], reason: '$_share $key');
        }
        expect(live.keys, contains(_candidates));
        final tool = live[_candidates]!;
        expect(
          tool['annotations'],
          allOf(
            containsPair('readOnlyHint', true),
            containsPair('destructiveHint', false),
          ),
        );
        expect(tool['securitySchemes'], [
          containsPair('scopes', [readScope]),
        ]);
        final input = requireJsonMap(tool['inputSchema']);
        expect(input['required'], ['request_id']);
        expect(
          requireJsonMap(input['properties'])['request_id'],
          containsPair('type', 'string'),
        );
        expect(tool['outputSchema'], containsPair('type', 'object'));
      },
    );

    test(
      'anonymous and write-only clients receive challenges, not people',
      () async {
        final peer = await mutual('Private neighbour');
        final args = {'request_id': request.id};
        final anonymous = await api.probe.post(
          'tools/call',
          revision: legacyMcp,
          params: {'name': _candidates, 'arguments': args},
        );
        expectMcpUnauthenticated(anonymous);
        final writeOnly = await api.issueGrant(scopes: requestScopes);
        final denied = await callPeopleReadTool(
          api,
          writeOnly.access,
          _candidates,
          args,
        );
        expectMcpScopeDenial(denied, readScope);
        for (final response in [anonymous, denied]) {
          expect(response.body, isNot(contains(peer)));
          expect(response.body, isNot(contains('Private neighbour')));
          expect(response.body, isNot(contains('"candidates"')));
        }
      },
    );

    test('revoking the grant stops subsequent recipient previews', () async {
      final peer = await request.recipient();
      final listed = await preview();
      await api.expectMutationSuccess(
        request.authorJwt,
        revokeGrant(writer.grant.id),
        'agentGrantRevoke',
      );
      final denied = await preview();
      expectMcpUnauthenticated(denied);
      expect(denied.body, isNot(contains(peer)));
      expect(_ids(listed), contains(peer));
    });

    test(
      'lists the domain order, display names and all four reach reasons without scores',
      () async {
        token = await people.token(grantOwner); // Read scope alone suffices.
        final direct = await mutual('Zoe');
        final via = await mutual('Amal');
        final wider = await people.createUser('Sam');
        await api.oauth.query(
          'INSERT INTO test_scores VALUES (@viewer, @peer, @ctx)',
          {'viewer': grantOwner, 'peer': wider, 'ctx': _context},
        );
        final helper = await people.createUser('Lee');
        await connect(grantOwner, direct);
        await connect(direct, via);
        await workTogether(helper);
        final expected = await getIt<ForwardCandidatesCase>().fetch(
          viewerId: grantOwner,
          context: _context,
        );
        final kinds = {
          for (final user in expected) user.id: user.forwardReach!.kind,
        };
        expect(kinds[direct], ForwardReachKind.direct);
        expect(kinds[via], ForwardReachKind.viaConnection);
        expect(kinds[wider], ForwardReachKind.wider);
        expect(kinds[helper], ForwardReachKind.sharedRequest);
        final response = await preview();
        final rows = _rows(response);
        expect(rows.map((row) => row['id']), expected.map((user) => user.id));
        for (final (index, user) in expected.indexed) {
          final row = rows[index];
          expect(
            row['displayName'] ?? row['display_name'],
            anyOf(user.displayName, readText(user.displayName)),
          );
          expect(row['reason'], switch (user.forwardReach!.kind) {
            ForwardReachKind.direct => 'direct',
            ForwardReachKind.viaConnection => 'via_connection',
            ForwardReachKind.sharedRequest => 'shared_request',
            ForwardReachKind.wider => 'wider',
          });
        }
        _noScores(readToolOutput(response));
      },
    );

    // Discover context on the list tool or a dedicated read, rather than
    // requiring the list and the single-person projection to share a schema.
    Future<void> checkContext(
      String id,
      ForwardCandidateContextStatus status, {
      String? hiddenName,
    }) async {
      final expected = await getIt<ForwardCandidateContextCase>().load(
        viewerId: grantOwner,
        candidateId: id,
        context: _context,
      );
      expect(expected.status, status, reason: 'domain precondition');
      final available = await tools();
      expect(available.map((tool) => tool['name']), contains(_candidates));
      if (hiddenName == null) expect(_ids(await preview()), contains(id));
      final tool = available.firstWhere(
        (tool) {
          final name = tool['name']! as String;
          return name.contains('forward') &&
              name.contains('context') &&
              name.contains('candidate');
        },
        orElse: () =>
            available.singleWhere((tool) => tool['name'] == _candidates),
      );
      final fields = requireJsonMap(
        requireJsonMap(tool['inputSchema'])['properties'],
      );
      final key = ['candidate_id', 'person_id', 'user_id', 'candidateId']
          .firstWhere(
            fields.containsKey,
            orElse: () => 'candidate_id',
          );
      final response = await readCandidates(tool['name']! as String, {
        'request_id': request.id,
        key: id,
      });
      final output = readToolOutput(response);
      _noScores(output);
      final context = requireJsonMap(
        output['context'] ?? output['candidate_context'] ?? output,
      );
      expect(context['status'], switch (expected.status) {
        ForwardCandidateContextStatus.path => 'path',
        ForwardCandidateContextStatus.longPath => 'long_path',
        ForwardCandidateContextStatus.unavailable => 'unavailable',
      });
      final nodes = context['nodes'] ?? context['path'] ?? const [];
      expect(
        (nodes as List<Object?>).map(
          (node) => node is JsonObject ? node['id'] ?? node['user_id'] : node,
        ),
        expected.nodes.map((node) => node.id),
      );
      if (hiddenName != null) {
        expect(response.body, isNot(contains(hiddenName)));
        expect(response.body, isNot(contains(id)));
        for (final entry in context.entries) {
          if (RegExp('joined|name', caseSensitive: false).hasMatch(entry.key)) {
            expect(entry.value, isNull, reason: entry.key);
          }
        }
      }
    }

    // A real 101-hop route exists, but the provider's 100-edge snapshot
    // stops just before the last hop. Eligibility comes from mutual votes,
    // independently of whether that bounded graph can explain the route.
    Future<void> connectBeyondSnapshot(String peer) async {
      final route = [
        grantOwner,
        for (var i = 0; i < 100; i++) await people.createUser('Grower $i'),
        peer,
      ];
      for (var i = 1; i < route.length; i++) {
        await connect(route[i - 1], route[i]);
      }
      Future<Set<(String, String)>> snapshot(int limit) async => {
        for (final row in await api.oauth.query(
          'SELECT src, dst FROM public.mr_graph(@owner, @peer, @ctx, true, 0, @limit)',
          {'owner': grantOwner, 'peer': peer, 'ctx': _context, 'limit': limit},
        ))
          (row[0]! as String, row[1]! as String),
      };
      final hops = [
        for (var i = 1; i < route.length; i++) (route[i - 1], route[i]),
      ];
      expect(await snapshot(101), unorderedEquals(hops));
      expect(await snapshot(100), unorderedEquals(hops.take(100)));
    }

    for (final status in ForwardCandidateContextStatus.values) {
      test(
        'candidate context matches the authorized ${status.name} projection',
        () async {
          final name = 'Orchard assistant ${status.name}';
          final hidden = status == ForwardCandidateContextStatus.unavailable;
          final peer = hidden
              ? await people.createUser(name)
              : await mutual(name);
          if (status == ForwardCandidateContextStatus.path) {
            final middle = await mutual('Orchard coordinator');
            await connect(grantOwner, middle);
            await connect(middle, peer);
          } else if (status == ForwardCandidateContextStatus.longPath) {
            await connectBeyondSnapshot(peer);
          }
          expect(
            await domainIds(),
            hidden ? isNot(contains(peer)) : contains(peer),
          );
          await checkContext(peer, status, hiddenName: hidden ? name : null);
        },
      );
    }

    test(
      'distinguishes an active share, a dismissal and an unrestricted peer',
      () async {
        final shared = await request.recipient();
        final dismissed = await request.recipient();
        final fresh = await request.recipient();
        await request.forward(shared);
        await request.forward(dismissed);
        expect(
          await getIt<ForwardCase>().cantHelp(
            beaconId: request.id,
            userId: dismissed,
          ),
          isTrue,
        );
        // An unrelated Request to the same people must not inherit either restriction.
        final other = await ForwardShare.create(api);
        final byId = {for (final row in _rows(await preview())) row['id']: row};
        expect(byId.keys, containsAll([shared, dismissed, fresh]));
        expect(byId[shared]!['restrictions'], contains('already_shared'));
        expect(byId[shared]!['restrictions'], isNot(contains('dismissed')));
        expect(byId[dismissed]!['restrictions'], contains('dismissed'));
        expect(byId[fresh]!['restrictions'], anyOf(isNull, isEmpty));
        final unrelated = {
          for (final row in _rows(await preview(other.id))) row['id']: row,
        };
        for (final id in [shared, dismissed]) {
          expect(unrelated[id]!['restrictions'], anyOf(isNull, isEmpty));
        }
      },
    );

    test(
      'a sender reads the same candidates and forwards for a removed Request '
      'and for one that is not for its recipient',
      () async {
        final peer = await request.recipient();
        final fresh = await request.recipient();
        await request.forward(peer);
        await api.oauth.query(
          "UPDATE public.inbox_item SET status = 2, rejection_message = '', "
          "private_note = 'Too far away' "
          'WHERE user_id = @peer AND beacon_id = @id',
          {'peer': peer, 'id': request.id},
        );
        Future<Object?> outcome() async => (await api.oauth.query(
          'SELECT contact_outcome FROM public.beacon_forward_edge '
          'WHERE recipient_id = @peer AND beacon_id = @id',
          {'peer': peer, 'id': request.id},
        )).single.single;
        expect(await outcome(), outcomeRemoved);

        Future<List<JsonObject>> readings() async => [
          readToolOutput(await preview()),
          for (final tool in [
            'tentura_request_forward_tree',
            'tentura_request_inbound_forwards',
            'tentura_request_pending_forwards',
          ])
            readToolOutput(
              await readCandidates(tool, {'request_id': request.id}),
            ),
        ];

        final removed = await readings();
        final byId = {
          for (final row in jsonRows(removed.first['items'])) row['id']: row,
        };
        // What the sender may see of a rejection, whatever its private reason.
        expect(byId[peer]!['restrictions'], contains('dismissed'));
        expect(byId.keys, contains(fresh));
        expect(jsonRows(removed[1]['items']), hasLength(1));
        expect(jsonEncode(removed), isNot(contains('Too far away')));

        await api.oauth.query(
          'UPDATE public.beacon_forward_edge SET contact_outcome = 5 '
          'WHERE recipient_id = @peer AND beacon_id = @id',
          {'peer': peer, 'id': request.id},
        );
        expect(await outcome(), outcomeNotForMe);

        expect(await readings(), removed);
      },
    );

    test(
      'a sender reads the same candidates and forwards after the recipient '
      'removes the Request and after they call it «Not for me»',
      () async {
        final peer = await request.recipient();
        await request.forward(peer);
        await api.oauth.query(
          "UPDATE public.inbox_item SET private_note = 'Too far away' "
          'WHERE user_id = @peer AND beacon_id = @id',
          {'peer': peer, 'id': request.id},
        );
        final edgeId = (await request.edge(peer))['id']! as String;
        final jwt = await api.humanJwt(user: peer);
        Future<List<JsonObject>> readings() async => [
          readToolOutput(await preview()),
          for (final tool in [
            'tentura_request_forward_tree',
            'tentura_request_inbound_forwards',
            'tentura_request_pending_forwards',
          ])
            readToolOutput(
              await readCandidates(tool, {'request_id': request.id}),
            ),
        ];

        final removal =
            (await api.graphqlSuccess(
                  jwt,
                  'mutation { '
                  '${RemovalWire.field(RemovalWire.remove, request.id)} }',
                  RemovalWire.remove.operation,
                ))!
                as JsonObject;
        expect(removal[RemovalWire.applied], isTrue);
        final db = api.oauth.writer;
        expect((await readContact(db, edgeId)).outcome, outcomeRemoved);
        final removed = await readings();
        final id = removal[RemovalWire.decision]! as String;
        expect(
          jsonRows(
            removed.first['items'],
          ).singleWhere((row) => row['id'] == peer)['restrictions'],
          contains('dismissed'),
        );

        final upgraded =
            (await api.graphqlSuccess(
                  jwt,
                  'mutation { ${RemovalWire.field(RemovalWire.upgrade, id)} }',
                  RemovalWire.upgrade.operation,
                ))!
                as JsonObject;
        expect(upgraded[RemovalWire.applied], isTrue);
        expect((await readContact(db, edgeId)).outcome, outcomeNotForMe);

        expect(await readings(), removed);
        expect(jsonEncode(removed), isNot(contains(id)));
        expect(jsonEncode(removed), isNot(contains('Too far away')));
      },
    );

    test(
      'a sender reads the same candidates and forwards whatever the sweep '
      'recorded after the deadline',
      () async {
        final peer = await request.recipient();
        final fresh = await request.recipient();
        await request.forward(peer);
        final db = api.oauth.writer;
        final edgeId = (await request.edge(peer))['id']! as String;
        final other = await seedOtherForward(db, edgeId);

        Future<List<JsonObject>> readings() async => [
          readToolOutput(await preview()),
          for (final tool in [
            'tentura_request_forward_tree',
            'tentura_request_inbound_forwards',
            'tentura_request_pending_forwards',
          ])
            readToolOutput(
              await readCandidates(tool, {'request_id': request.id}),
            ),
        ];

        final unresolved = await readings();
        expect(_candidateIds(unresolved.first), containsAll([peer, fresh]));
        expect(jsonRows(unresolved[1]['items']), hasLength(1));

        for (final outcome in [
          outcomeNoEvidence,
          outcomeOpenedSilent,
          outcomePassedOver,
        ]) {
          await prepareSweepOutcome(
            db,
            edgeId: edgeId,
            otherBeaconId: other,
            outcome: outcome,
          );
          await getIt<ContactResolutionSweepCase>().runDue();
          expect((await readContact(db, edgeId)).outcome, outcome);

          expect(await readings(), unresolved, reason: 'outcome $outcome');
        }
      },
    );

    test(
      'a sender reads the same candidates and counts whether or not the '
      'recipient was asked about them, refused or keeps them quiet',
      () async {
        final peer = await request.recipient();
        await request.forward(peer);
        final jwt = await api.humanJwt(user: peer);
        const quiet = QuietForwards();
        Future<List<JsonObject>> readings() async => [
          readToolOutput(await preview()),
          for (final tool in [
            'tentura_request_forward_tree',
            'tentura_request_inbound_forwards',
            'tentura_request_pending_forwards',
          ])
            readToolOutput(
              await readCandidates(tool, {'request_id': request.id}),
            ),
        ];
        final before = await readings();
        expect(_candidateIds(before.first), contains(peer));

        /// The recipient removes [times] other Requests of this sender.
        Future<void> removeOthers(int times) async {
          for (var i = 0; i < times; i++) {
            final other = await ForwardShare.create(api);
            await other.forward(peer);
            final removal =
                (await api.graphqlSuccess(
                      jwt,
                      'mutation { '
                      '${RemovalWire.field(RemovalWire.remove, other.id)} }',
                      RemovalWire.remove.operation,
                    ))!
                    as JsonObject;
            expect(removal[RemovalWire.applied], isTrue);
          }
        }

        /// The one question the recipient is being asked, about this sender.
        Future<PendingOffer> asked() async {
          final offer = (await quiet.state(peer)).offers.single;
          expect(offer.sender, grantOwner);
          expect(offer.kind, kindRequest);
          return offer;
        }

        await removeOthers(3);
        await asked();
        expect(await readings(), before, reason: 'asked');

        final change = await quiet.quietManually(peer, grantOwner);
        expect((await quiet.state(peer)).quiets, isNotEmpty);
        expect(await readings(), before, reason: 'manually quiet');
        await quiet.undoManual(peer, change);

        // Enough on their own, whether or not the earlier three still count.
        await removeOthers(3);
        await quiet.accept(peer, (await asked()).id);
        expect((await quiet.state(peer)).quiets, isNotEmpty);
        expect(await readings(), before, reason: 'quiet by consent');
        await quiet.showAsUsual(peer, grantOwner);

        await removeOthers(3);
        await quiet.decline(peer, (await asked()).id);
        expect((await quiet.state(peer)).offers, isEmpty);
        expect((await quiet.state(peer)).quiets, isEmpty);
        expect(await readings(), before, reason: 'refused');

        expect((await quiet.state(grantOwner)).quiets, isEmpty);
      },
    );

    for (final incoming in [true, false]) {
      test(
        '${incoming ? 'Their' : 'My'} block hides a teammate from both list and context',
        () async {
          const name = 'Hidden teammate';
          final peer = await mutual(name);
          await workTogether(peer);
          final visible = await mutual('Visible teammate');
          expect(await domainIds(), contains(peer));
          await block(
            incoming ? peer : grantOwner,
            incoming ? grantOwner : peer,
          );
          final response = await preview();
          expect(_ids(response), contains(visible));
          expect(response.body, isNot(contains(peer)));
          expect(response.body, isNot(contains(name)));
          await checkContext(
            peer,
            ForwardCandidateContextStatus.unavailable,
            hiddenName: name,
          );
        },
      );
    }

    for (final kind in ['unknown', 'malformed', 'Post', 'hidden', 'closed']) {
      test(
        '$kind ID gets the same private refusal as an unavailable share',
        () async {
          final peer = await mutual('Private candidate');
          final id = switch (kind) {
            'unknown' || 'Post' => generateId('B'),
            'malformed' => 'not-a-request',
            'hidden' => await people.createRequest(
              await people.createUser('Other author'),
              'Private project',
            ),
            _ => request.id,
          };
          if (kind == 'Post') {
            await api.oauth.query(
              '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, '', '', 1, 0, false, now())
''',
              {'id': id, 'author': grantOwner},
            );
            final root = generateId('M');
            await api.oauth.query(
              '''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @id, @author, 'Orchard chat')
''',
              {'root': root, 'id': id, 'author': grantOwner},
            );
            await api.oauth.query(
              'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @id',
              {'id': id, 'root': root},
            );
          } else if (kind == 'closed') {
            await api.oauth.query(
              'UPDATE public.beacon SET status = 6 WHERE id = @id',
              {'id': id},
            );
          }
          final response = await preview(id);
          final refusal = expectMcpRefusal(
            await send([peer], requestId: id),
            'request_unavailable',
          );
          expect(expectMcpRefusal(response, 'request_unavailable'), refusal);
          for (final leak in [
            peer,
            'Private candidate',
            'Private project',
            'Orchard chat',
            '"count"',
            '"candidates"',
            '"items"',
          ]) {
            expect(response.body, isNot(contains(leak)));
          }
        },
      );
    }

    test(
      'revoking mutual visibility after listing prevents delivery',
      () async {
        final peer = await request.recipient();
        expect(await domainIds(), contains(peer));
        final listed = await preview();
        await api.oauth.query(
          '''
DELETE FROM public.vote_user WHERE (subject = @owner AND object = @peer)
  OR (subject = @peer AND object = @owner)
''',
          {'owner': grantOwner, 'peer': peer},
        );
        expect(await domainIds(), isNot(contains(peer)));
        final response = await send([peer]);
        final result = requireResult(response);
        if (result['isError'] == true) {
          expectMcpRefusal(response, 'request_unavailable');
        } else {
          expect(
            requireJsonMap(result['structuredContent'])['delivered'],
            isEmpty,
          );
        }
        expect(await edges(), isEmpty);
        expect(_ids(listed), contains(peer));
      },
    );

    test('a new block skips just that recipient at share time', () async {
      final blocked = await request.recipient();
      final allowed = await request.recipient();
      final listed = await preview();
      await block(blocked, grantOwner);
      final result = requireJsonMap(
        expectApplied(await send([blocked, allowed]))['structuredContent'],
      );
      expect(result['delivered'], [allowed]);
      expect(result['skipped'], [
        {'recipient_id': blocked, 'reason': 'blocked'},
      ]);
      expect(await edges(), [allowed]);
      expect(_ids(listed), containsAll([blocked, allowed]));
    });

    test(
      'preview has no outward effects and replay shares only with the approved person',
      () async {
        final a = await request.recipient();
        final b = await request.recipient();
        final c = await request.recipient();
        Future<List<Object?>> counts() async => (await api.oauth.query('''
SELECT (SELECT count(*) FROM public.beacon_forward_edge),
       (SELECT count(*) FROM public.inbox_item),
       (SELECT count(*) FROM public.agent_operation_effect),
       (SELECT coalesce(sum(units), 0) FROM public.agent_budget_usage)
''')).single.toList();
        final before = await counts();
        final listed = await preview();
        expect(await counts(), before);
        expect(await edges(), isEmpty);
        for (var attempt = 0; attempt < 2; attempt++) {
          final result = requireJsonMap(
            expectApplied(await send([a]))['structuredContent'],
          );
          expect(result['delivered'], [a]);
          expect(await edges(), [a]);
        }
        final usage = await AgentBudgetPgFixture(api.oauth).usage(writer.grant);
        expect(usage.values, [1]);
        final effects = await api.oauth.query(
          '''
SELECT entity_id FROM public.agent_operation_effect
WHERE grant_id = @grant::uuid AND tool = @tool AND outcome = 'created'
''',
          {'grant': writer.grant.id, 'tool': _share},
        );
        expect(effects.map((row) => row.single), [a]);
        expect(
          await api.graphqlSuccess(
            await api.humanJwt(user: a),
            'query { beaconEligibleInboundForwards(id: "${request.id}") { senderId } }',
            'beaconEligibleInboundForwards',
          ),
          [
            {'senderId': grantOwner},
          ],
        );
        expect(_ids(listed), containsAll([a, b, c]));
      },
    );
  });
});

Future<void>
_candidateContextReads() => registerGrantTests('candidate_routes', (
  fixture,
) {
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());

  for (final missing in [false, true]) {
    test(
      missing
          ? 'an unresolved intermediary retains its position without identity or trust claims'
          : 'candidate context preserves ordered ids and adds roles and untrusted names without scores',
      () async {
        final api = fixture();
        final people = PeopleReadPgFixture(api);
        final request = await ForwardShare.create(api);
        await api.oauth.query(
          'UPDATE public.beacon SET context = @context WHERE id = @id',
          {'context': _context, 'id': request.id},
        );
        await api.oauth.query(
          'UPDATE public."user" SET display_name = @name WHERE id = @id',
          {'name': 'Me', 'id': grantOwner},
        );
        final peer = await people.createUser('Orchard assistant');
        final token = await people.token(grantOwner);
        Future<JsonObject> context() async {
          final response = await callPeopleReadTool(api, token, _candidates, {
            'request_id': request.id,
            'candidate_id': peer,
          });
          final output = readToolOutput(response);
          _noScores(output);
          expect(
            jsonEncode(output),
            isNot(
              matches(
                RegExp(
                  r'\b(trust(?:ed|worthy|s)?|merit|reliable)\b|"(?:isTrusted|trustLevel|trustScore)"',
                  caseSensitive: false,
                ),
              ),
            ),
          );
          return requireJsonMap(output['context']);
        }

        final unavailable = await context();
        expect(unavailable['status'], 'unavailable');
        expect(unavailable['nodes'], <Object?>[]);
        await people.voteFor(grantOwner, peer);
        await people.voteFor(peer, grantOwner);
        final beyond = await context();
        expect(beyond['status'], 'long_path');
        expect(beyond['nodes'], <Object?>[]);

        // Only substitute the external graph boundary. Its snapshot may
        // reference a person no longer present in the local user projection.
        final middle = missing
            ? generateId('U')
            : await people.createUser('Orchard coordinator');
        await api.oauth.query('''
CREATE OR REPLACE FUNCTION public.mr_graph(
  ego text, focus text, context text DEFAULT '',
  positive_only boolean DEFAULT false, index bigint DEFAULT 0, count bigint DEFAULT 16
) RETURNS TABLE (
  src text, dst text, weight double precision,
  score_value_of_dst double precision, score_value_of_ego double precision,
  score_cluster_of_dst integer, score_cluster_of_ego integer
) LANGUAGE sql STABLE AS \$route\$
  SELECT hop.a, hop.b, 1::double precision, 0::double precision,
         0::double precision, 0, 0
  FROM (VALUES (ego, '$middle'::text), ('$middle'::text, '$peer'::text)) hop(a, b)
  WHERE context = '$_context' AND focus = '$peer'
\$route\$
''');
        final path = await context();
        expect(path['status'], 'path');
        final nodes = jsonRows(path['nodes']);
        expect(nodes.map((n) => n['id']), [
          grantOwner,
          if (missing) null else middle,
          peer,
        ]);
        expect(nodes.map((n) => n['kind']), [
          'viewer',
          if (missing) 'unavailable' else 'person',
          'candidate',
        ]);
        expect(nodes.first['displayName'], readText('Me'));
        expect(nodes.last['displayName'], readText('Orchard assistant'));
        if (missing) {
          expect(nodes[1], containsPair('id', null));
          expect(nodes[1], containsPair('displayName', null));
          expect(jsonEncode(path), isNot(contains(middle)));
        } else {
          expect(nodes[1]['displayName'], readText('Orchard coordinator'));
        }
      },
    );
  }
});
