@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_refusal_fixture.dart';

const _tool = 'tentura_person_explain_reachability';

Future<void> main() => McpPgFixture.register('person_reachability', (fixture) {
  group('Explaining why a person is reachable', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String token;

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewer = await data.createUser('Garden organizer');
    });

    Future<http.Response> explain(String person) =>
        callPeopleReadTool(harness, token, _tool, {'person_id': person});

    Future<JsonObject> explanation(String person) async =>
        readToolOutput(await explain(person));

    Future<void> voteBetween(String a, String b) async {
      await data.voteFor(a, b);
      await data.voteFor(b, a);
    }

    Future<void> block(String blocker, String blocked) => harness.oauth.query(
      'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
      'VALUES (@blocker, @blocked, @blocker)',
      {'blocker': blocker, 'blocked': blocked},
    );

    Future<void> join(String request, String person) => harness.oauth.query(
      'INSERT INTO public.beacon_participant '
      '(beacon_id, user_id, role, status, room_access) '
      'VALUES (@request, @person, 2, 0, 3)',
      {'request': request, 'person': person},
    );

    Future<Set<String>> domainVisible(Iterable<String> peers) =>
        getIt<PersonVisibilityRepositoryPort>().personVisiblePeerIds(
          viewerId: viewer,
          peerIds: peers,
          context: '',
        );

    test(
      'names mutual visibility for a mutual peer and the shared active Request '
      'for a bond-only peer, matching the forwarding visibility rule',
      () async {
        final mutual = await data.createUser('Mutual neighbour');
        await voteBetween(viewer, mutual);
        final bond = await data.createUser('Fellow helper');
        final request = await data.createRequest(viewer, 'Plant new trees');
        await join(request, bond);
        final oneWay = await data.createUser('Someone I follow');
        await data.voteFor(viewer, oneWay);
        token = await data.token(viewer);

        final mutualOut = await explanation(mutual);
        expect(mutualOut['reachable'], isTrue);
        expect(
          jsonRows(mutualOut['reasons']),
          contains(equals({'kind': 'mutual_visibility'})),
        );

        final bondOut = await explanation(bond);
        expect(bondOut['reachable'], isTrue);
        expect(
          jsonRows(bondOut['reasons']),
          contains(
            equals({
              'kind': 'shared_active_request',
              'ids': [request],
            }),
          ),
        );

        final visible = await domainVisible([mutual, bond, oneWay]);
        for (final peer in [mutual, bond, oneWay]) {
          final response = await explain(peer);
          final result = requireResult(response);
          if (result['isError'] == true) {
            // An unreadable person is never reachable under the domain rule.
            expect(visible, isNot(contains(peer)), reason: response.body);
            continue;
          }
          expect(
            readToolOutput(response)['reachable'],
            visible.contains(peer),
            reason: 'reachable must follow personVisiblePeerIds for $peer',
          );
        }
      },
    );

    test(
      'gives one identical unavailable refusal for a missing ID, a person I '
      'cannot read and a person who blocked me',
      () async {
        final stranger = await data.createUser('Unrelated organizer');
        final blocker = await data.createUser('Former neighbour');
        await voteBetween(viewer, blocker);
        final request = await data.createRequest(viewer, 'Shared cleanup');
        await join(request, blocker);
        await block(blocker, viewer);
        token = await data.token(viewer);

        final bodies = <Object?>[];
        for (final person in [generateId('U'), stranger, blocker]) {
          final response = await explain(person);
          final details = expectMcpRefusal(response, 'person_unavailable');
          expect(
            details,
            {'code': 'person_unavailable', 'message': 'Person is unavailable'},
            reason: response.body,
          );
          expect(response.body, isNot(contains(request)));
          bodies.add(_withoutRpcId(response.body));
        }
        expect(bodies.toSet(), hasLength(1), reason: '$bodies');
      },
    );

    test(
      'says a person I blocked is not reachable without shared Requests or '
      'intermediaries',
      () async {
        final blocked = await data.createUser('Blocked neighbour');
        final friend = await data.createUser('Common friend');
        await voteBetween(viewer, blocked);
        await voteBetween(viewer, friend);
        await voteBetween(friend, blocked);
        final request = await data.createRequest(viewer, 'Shared cleanup');
        await join(request, blocked);
        await join(request, friend);
        await block(viewer, blocked);
        token = await data.token(viewer);

        final response = await explain(blocked);
        final output = readToolOutput(response);
        expect(output['reachable'], isFalse);
        expect(response.body, isNot(contains(request)));
        expect(response.body, isNot(contains(friend)));
        expect(response.body, isNot(contains('Common friend')));
        for (final reason in jsonRows(output['reasons'] ?? const <Object?>[])) {
          expect(reason['ids'], anyOf(isNull, isEmpty), reason: '$reason');
          expect(reason['n'], anyOf(isNull, 0), reason: '$reason');
        }
      },
    );

    test(
      'counts and lists only intermediaries I can see: adding hidden or '
      'blocked intermediaries changes nothing',
      () async {
        final target = await data.createUser('Garden neighbour');
        final shared = await data.createUser('Visible common friend');
        await voteBetween(viewer, target);
        await voteBetween(viewer, shared);
        await voteBetween(shared, target);
        token = await data.token(viewer);

        final before = await explanation(target);
        expect(before['reachable'], isTrue);
        expect(
          jsonRows(before['reasons']),
          contains(
            equals({
              'kind': 'mutual_connections',
              'n': 1,
              'ids': [shared],
            }),
          ),
        );

        // Connected to the target only: the viewer cannot read this person.
        const hiddenName = 'Hidden go-between';
        final hidden = await data.createUser(hiddenName);
        await voteBetween(hidden, target);
        // Connected to both, then blocked by the viewer.
        const blockedName = 'Blocked go-between';
        final blockedByMe = await data.createUser(blockedName);
        await voteBetween(viewer, blockedByMe);
        await voteBetween(blockedByMe, target);
        await block(viewer, blockedByMe);
        // Connected to both, then blocking the viewer.
        const blockerName = 'Blocking go-between';
        final blocksMe = await data.createUser(blockerName);
        await voteBetween(viewer, blocksMe);
        await voteBetween(blocksMe, target);
        await block(blocksMe, viewer);

        final intermediaries = [hidden, blockedByMe, blocksMe];
        expect(
          await domainVisible(intermediaries),
          isEmpty,
          reason: 'Precondition: the added intermediaries are not visible',
        );

        final response = await explain(target);
        expect(readToolOutput(response), before);
        for (final leaked in [
          ...intermediaries,
          hiddenName,
          blockedName,
          blockerName,
        ]) {
          expect(response.body, isNot(contains(leaked)));
        }
      },
    );
  });
});

Object? _withoutRpcId(String body) {
  final decoded = jsonDecode(body);
  return decoded is Map<String, Object?>
      ? jsonEncode({...decoded}..remove('id'))
      : body;
}
