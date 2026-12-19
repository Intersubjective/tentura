import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const overviewTool = 'tentura_overview';
const peopleListTool = 'tentura_people_list';
const personGetTool = 'tentura_person_get';
const tagsListTool = 'tentura_tags_list';
const fieldGetTool = 'tentura_field_get';

const peopleReadTools = [
  overviewTool,
  peopleListTool,
  personGetTool,
  tagsListTool,
  fieldGetTool,
];

typedef JsonObject = Map<String, Object?>;

Future<http.Response> callPeopleReadTool(
  McpPgFixture harness,
  String token,
  String tool, [
  JsonObject arguments = const {},
]) => harness.probe.post(
  'tools/call',
  token: token,
  revision: '2025-11-25',
  params: {'name': tool, 'arguments': arguments},
);

JsonObject readToolOutput(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  final payload = result['structuredContent'];
  expect(payload, isA<JsonObject>(), reason: response.body);
  final content = jsonRows(result['content']);
  expect(content, [containsPair('type', 'text')]);
  expect(jsonDecode(content.single['text']! as String), payload);
  return payload! as JsonObject;
}

List<JsonObject> jsonRows(Object? value) {
  expect(value, isA<List<Object?>>());
  return (value! as List<Object?>).cast<JsonObject>();
}

Matcher readText(String text, {String? by, String? author}) => allOf(
  isA<JsonObject>().having(
    (envelope) => envelope.keys,
    'fields',
    unorderedEquals(['text', 'by', 'author', 'untrusted']),
  ),
  containsPair('text', text),
  containsPair('by', by ?? isIn(['self', 'other', 'system'])),
  containsPair('author', author ?? anyOf(isA<String>(), isNull)),
  containsPair('untrusted', true),
);

final class PeopleReadPgFixture {
  PeopleReadPgFixture(this.harness);

  final McpPgFixture harness;

  /// Disposable databases lack the external MeritRank functions used
  /// by the forward picker. Empty until a test supplies rows in test_scores.
  Future<void> installForwardGraph() async {
    final db = harness.oauth;
    await db.query(
      'CREATE TABLE test_scores (viewer text, peer text, ctx text)',
    );
    await db.query(r'''
CREATE FUNCTION public.mr_mutual_scores(text, text) RETURNS TABLE (
  src text, dst text, score_value_of_src double precision, score_value_of_dst double precision
) LANGUAGE sql STABLE AS $scores$
  SELECT viewer, peer, 0.618::double precision, 0.723::double precision
  FROM test_scores WHERE viewer = $1 AND ctx = $2
$scores$
''');
    await db.query('''
CREATE FUNCTION public.mr_node_score(text, text, text)
RETURNS TABLE (score_value_of_src double precision) LANGUAGE sql STABLE AS
  'SELECT 0::double precision WHERE false'
''');
    // As in the GraphQL path-ordering suite, control just the external
    // graph feed. A wrong Request context must not produce the path.
    await db.query(r'''
CREATE OR REPLACE FUNCTION public.mr_graph(
  ego text, focus text, context text DEFAULT '',
  positive_only boolean DEFAULT false, index bigint DEFAULT 0, count bigint DEFAULT 16
) RETURNS TABLE (
  src text, dst text, weight double precision,
  score_value_of_dst double precision, score_value_of_ego double precision,
  score_cluster_of_dst integer, score_cluster_of_ego integer
) LANGUAGE sql STABLE AS $snapshot$
  SELECT e.subject, e.object, e.target_w, 0::double precision,
         0::double precision, 0::integer, 0::integer
  FROM public.user_trust_edge e
  WHERE e.target_w > 0 AND context = 'gardening'
  ORDER BY (e.object = focus), e.subject, e.object
  LIMIT $6 OFFSET $5
$snapshot$
''');
  }

  Future<String> createUser(String name) async {
    final id = generateId('U');
    await harness.oauth.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @name, @key)',
      {
        'id': id,
        'name': name,
        'key': base64Encode(utf8.encode(id.padRight(32, '0'))),
      },
    );
    return id;
  }

  Future<String> token(
    String owner, {
    List<String> scopes = const ['tentura.read'],
  }) async {
    final oauth = harness.oauth;
    final code = await oauth.approveCode(
      browserSession: await oauth.session(user: owner),
      scopes: scopes,
    );
    return (await expectIssuedTokens(await oauth.redeem(code))).access;
  }

  Future<String> createPhantom(String owner, String name) async {
    final id = generateId('PH');
    await ownerWrite(
      owner,
      'INSERT INTO public.phantom (id, owner_id, display_name) '
      'VALUES (@id, @owner, @name)',
      {'id': id, 'owner': owner, 'name': name},
    );
    return id;
  }

  Future<String> createTag(String owner, String name, {int order = 0}) async {
    final id = generateId('PT');
    await ownerWrite(
      owner,
      'INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord) '
      "VALUES (@id, @owner, @name, 'T', 0, @order)",
      {'id': id, 'owner': owner, 'name': name, 'order': order},
    );
    return id;
  }

  Future<void> tagPhantom(String owner, String tag, String phantom) =>
      ownerWrite(
        owner,
        'INSERT INTO public.phantom_tag_member '
        '(tag_id, owner_id, phantom_id, source) VALUES (@tag, @owner, @id, 0)',
        {'tag': tag, 'owner': owner, 'id': phantom},
      );

  Future<void> tagUser(String owner, String tag, String user) => ownerWrite(
    owner,
    'INSERT INTO public.person_tag_member '
    '(tag_id, owner_id, person_id, source) VALUES (@tag, @owner, @id, 0)',
    {'tag': tag, 'owner': owner, 'id': user},
  );

  Future<void> invite(String owner, String phantom, String name) => ownerWrite(
    owner,
    'INSERT INTO public.invitation (user_id, phantom_id, addressee_name) '
    'VALUES (@owner, @phantom, @name)',
    {'owner': owner, 'phantom': phantom, 'name': name},
  );

  Future<void> voteFor(String owner, String peer) => harness.oauth.query(
    'INSERT INTO public.vote_user (subject, object, amount) '
    'VALUES (@owner, @peer, 1)',
    {'owner': owner, 'peer': peer},
  );

  Future<String> createRequest(String author, String title) async {
    final id = generateId('B');
    await harness.oauth.query(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, @title, '', 0, 0, false, now())
''',
      {'id': id, 'author': author, 'title': title},
    );
    return id;
  }

  Future<void> ownerWrite(String owner, String sql, JsonObject parameters) =>
      harness.oauth.writer.executeWithOwnerScopes(
        [owner],
        Sql.named(sql),
        parameters: parameters,
      );
}
