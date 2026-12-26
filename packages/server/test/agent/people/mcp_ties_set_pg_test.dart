@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const _tool = 'tentura_ties_set';

// Any claim that a tie can be seen by whoever sees the phantom.
final _sharedVisibility = RegExp(
  'visible to (?:people|others|anyone|everyone|users) who can see',
  caseSensitive: false,
);

Future<void> main() => McpPgFixture.register('ties_set', (fixture) {
  group('Managing suggested ties through MCP', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;
    late String phantom;
    late JsonObject properties;
    late String advertised;

    setUp(() async {
      harness = fixture();
      people = PeopleReadPgFixture(harness);
      owner = await people.createUser('Field owner');
      token = await people.token(
        owner,
        scopes: ['tentura.read', 'people.write'],
      );
      phantom = await people.createPhantom(owner, 'Anna');
      final tools = listedMcpTools(await listMcpTools(harness.probe, token));
      advertised = jsonEncode([
        for (final tool in tools)
          if (tool['name'] == _tool) tool,
      ]);
      final schema = tools
          .where((tool) => tool['name'] == _tool)
          .map((tool) => tool['inputSchema']! as JsonObject)
          .singleOrNull;
      properties = schema?['properties'] as JsonObject? ?? const {};
    });

    // Follow the advertised ID fields when present. The defaults also let an
    // undiscovered tool receive a tools/call, so the baseline shows its RPC error.
    String field(List<String> names) =>
        names.where(properties.containsKey).firstOrNull ?? names.first;

    Future<http.Response> call(JsonObject arguments, {String? bearer}) =>
        harness.probe.post(
          'tools/call',
          token: bearer ?? token,
          revision: '2025-11-25',
          params: {'name': _tool, 'arguments': arguments},
        );

    Future<http.Response> create(
      String from,
      String to, {
      String? bearer,
      String operation = 'create-tie',
    }) => call({
      'operation_id': operation,
      field(['from', 'from_id', 'fromId']): from,
      field(['to', 'to_id', 'toId']): to,
      'kind': 'know_each_other',
    }, bearer: bearer);

    Future<http.Response> remove(String id) => call({
      'operation_id': 'remove-tie',
      field(['tie_id', 'id', 'tieId']): id,
    });

    Future<List<JsonObject>> ties(String author) async => [
      for (final row in await harness.oauth.query(
        '''
SELECT id, author_id, from_user_id, from_phantom_id, to_user_id, to_phantom_id, kind
FROM public.phantom_tie WHERE author_id = @author
''',
        {'author': author},
      ))
        row.toColumnMap(),
    ];

    Future<void> expectVisible(String id) async {
      final response = await callPeopleReadTool(harness, token, personGetTool, {
        'person_id': id,
      });
      expect(readToolOutput(response)['id'], id);
    }

    Future<String> expectCreated(
      http.Response response, {
      String? fromUser,
      String? fromPhantom,
      String? toUser,
      String? toPhantom,
    }) async {
      final result = requireResult(response);
      expect(result['isError'], isNot(true), reason: response.body);
      expect(result['structuredContent'], isA<JsonObject>());
      final output = result['structuredContent']! as JsonObject;
      final rows = await ties(owner);
      expect(rows, hasLength(1));
      final id = rows.single['id'];
      expect(id, isA<String>().having((value) => value, 'tie ID', isNotEmpty));
      expect(output['tie_id'] ?? output['id'] ?? output['tieId'], id);
      expect(rows.single, {
        'id': id,
        'author_id': owner,
        'from_user_id': fromUser,
        'from_phantom_id': fromPhantom,
        'to_user_id': toUser,
        'to_phantom_id': toPhantom,
        'kind': 'know_each_other',
      });
      expect(
        response.body,
        isNot(matches(_sharedVisibility)),
        reason: 'Only the author can see a suggested tie',
      );
      return id! as String;
    }

    JsonObject expectRefused(http.Response response) {
      final result = requireResult(response);
      expect(result['isError'], isTrue, reason: response.body);
      final details = toolErrorDetails(result);
      expect(details, containsPair('code', isNotEmpty));
      return details;
    }

    test('a tie between two real users explains the endpoint rule', () async {
      final peer = await people.createUser('Visible neighbour');
      await people.voteFor(owner, peer);
      await expectVisible(peer);
      final response = await create(owner, peer);
      expect(await ties(owner), isEmpty);
      expectRefused(response);
      expect(
        response.body,
        matches(
          RegExp(
            'tie[ _-]+endpoints?|endpoints?[ _-]+(?:are[ _-]+)?invalid|'
            'real[ _-]+(?:to[ _-]+)?real|two real (?:people|users)|'
            r'(?:requires?|needs?|at least)\b[^"}]*\bphantom|phantom[ _-]+required',
            caseSensitive: false,
          ),
        ),
      );
    });

    test('a caller can tie themselves to their own phantom', () async {
      await expectCreated(
        await create(owner, phantom),
        fromUser: owner,
        toPhantom: phantom,
      );
    });

    test(
      'the same tie created again under a new operation is refused with a code and stored once',
      () async {
        await expectCreated(
          await create(owner, phantom),
          fromUser: owner,
          toPhantom: phantom,
        );
        final again = await call({
          'operation_id': 'create-tie-again',
          field(['from', 'from_id', 'fromId']): owner,
          field(['to', 'to_id', 'toId']): phantom,
          'kind': 'know_each_other',
        });
        expectRefused(again);
        expect(await ties(owner), hasLength(1));
      },
    );

    test('a caller can tie two phantoms they imported', () async {
      final imported = await getIt<PhantomCase>().importRows(
        ownerId: owner,
        keepContacts: false,
        contacts: const [
          PhantomImportRow((name: 'Boris', emails: [], phones: [])),
          PhantomImportRow((name: 'Clara', emails: [], phones: [])),
        ],
      );
      expect(imported.created, hasLength(2));
      final from = imported.created[0].id;
      final to = imported.created[1].id;
      await expectCreated(
        await create(from, to),
        fromPhantom: from,
        toPhantom: to,
      );
    });

    test('a caller can tie their phantom to a visible real user', () async {
      final peer = await people.createUser('Visible neighbour');
      await people.voteFor(owner, peer);
      await expectVisible(peer);
      await expectCreated(
        await create(phantom, peer),
        fromPhantom: phantom,
        toUser: peer,
      );
    });

    test('the tool does not say that ties are visible to others', () async {
      final response = await create(owner, phantom);
      await expectCreated(response, fromUser: owner, toPhantom: phantom);
      expect(advertised, contains(_tool));
      expect(advertised, isNot(matches(_sharedVisibility)));
    });

    test(
      'a visible peer’s phantom is refused at either end like a missing one',
      () async {
        final peer = await people.createUser('Visible neighbour');
        final foreign = await people.createPhantom(peer, 'Their contact');
        await harness.oauth.query(
          '''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
''',
          {
            'viewer': owner,
            'peers': TypedValue(Type.textArray, [peer]),
          },
        );
        final visible = await harness.oauth.query(
          "SELECT unnest(public.person_visible_peer_ids_tx(@viewer, '')) AS id",
          {'viewer': owner},
        );
        expect(visible.map((row) => row.toColumnMap()['id']), contains(peer));
        final missing = generateId('PH');
        var attempt = 0;
        for (final (from, to) in <(String?, String?)>[
          (owner, null),
          (phantom, null),
          (null, phantom),
          (null, owner),
        ]) {
          final refusals = [
            for (final id in [foreign, missing])
              expectRefused(
                await create(
                  from ?? id,
                  to ?? id,
                  operation: 'refused-${attempt++}',
                ),
              ),
          ];
          expect(await ties(owner), isEmpty);
          expect(refusals.first, containsPair('code', 'tie_unavailable'));
          expect(refusals.first, refusals.last);
        }
      },
    );

    test('a caller can remove their own tie by its returned ID', () async {
      final id = await expectCreated(
        await create(owner, phantom),
        fromUser: owner,
        toPhantom: phantom,
      );
      final response = await remove(id);
      expect(
        requireResult(response)['isError'],
        isNot(true),
        reason: response.body,
      );
      expect(await ties(owner), isEmpty);
    });

    test('a caller cannot remove another author’s tie by ID', () async {
      final peer = await people.createUser('Other author');
      final otherPhantom = await people.createPhantom(peer, 'Other contact');
      final id = await getIt<PhantomTieCase>().create(
        author: peer,
        from: PersonSubject.user(peer),
        to: PersonSubject.phantom(otherPhantom),
        kind: PhantomTieKind.knowEachOther,
      );
      final before = await ties(peer);
      expect(before, [containsPair('id', id)]);
      final response = await remove(id);
      expect(await ties(peer), before);
      expectRefused(response);
    });

    test(
      'a grant without people.write is challenged and creates no tie',
      () async {
        final readOnly = await people.token(owner);
        final response = await create(owner, phantom, bearer: readOnly);
        expect(await ties(owner), isEmpty);
        requireInsufficientScope(response, 'people.write');
      },
    );
  });
});
