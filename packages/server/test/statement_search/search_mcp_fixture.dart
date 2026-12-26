import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../support/field_content_fixture.dart';
import '../support/field_search_api.dart';
import '../support/search_index_maintenance.dart';
import 'statement_mcp_fixture.dart';

const searchTool = 'tentura_field_search';
const candidatesTool = 'tentura_request_forward_candidates';
const shareTool = 'tentura_request_share';

/// Enough to search and to share.
const sharingScopes = ['tentura.read', 'requests.write'];

JsonObject _object(Object? value, String what) {
  expect(value, isA<JsonObject>(), reason: what);
  return value! as JsonObject;
}

/// The search and recipient tools beside the GraphQL operations that they have
/// to agree with. The viewer of [f] is the one who asks.
///
/// Contract to implement:
///  * `tentura_field_search` adds `availability` and `emptyReason`, a `reason`
///    in every row and a `quote` in every row of `people`: null for a match by
///    name alone, else `statementId`, `revisionId`, `authorId`, the untrusted
///    `text`, `highlights {start, end, kind}` and, if the caller may read the
///    linked Request, `request {id, title}`;
///  * `tentura_request_forward_candidates` takes `suggest: true` and `query`,
///    and then adds `suggestions {query, people, availability}`.
final class SearchMcpFixture {
  SearchMcpFixture(this.f);

  final StatementMcpFixture f;
  late final content = FieldContentFixture(f.mcp.oauth.writer, f.viewer);
  late final index = SearchIndexMaintenance(f.mcp.oauth.writer);
  var _serial = 0;

  /// The body of the last tools/call response.
  String get lastBody => f.transcript.last.body;

  // People and their statements.

  /// Someone whom the viewer and the author see, and who sees them.
  Future<String> acquaintance([String name = 'Helper']) async {
    final id = await f.people.createUser(name);
    await f.trust(f.viewer, id);
    await f.trust(f.author, id);
    return id;
  }

  /// An approved statement, beyond the submission limits.
  Future<StatementIds> approved(
    String text, {
    String? by,
    String? about,
    String? request,
  }) async {
    final store = getIt<StatementRepositoryPort>();
    final ids = await store.create(
      authorId: by ?? f.author,
      subjectId: about ?? f.subject,
      text: text,
      submissionKey: 'search-${++_serial}',
      requestId: request,
    );
    await store.decide(
      statementId: ids.statementId,
      revisionId: ids.revisionId,
      decision: 'approved',
    );
    return ids;
  }

  /// An acquaintance whose only statement is [text], by the author.
  Future<String> described(String text) async {
    final id = await acquaintance();
    await approved(text, about: id);
    return id;
  }

  Future<void> withdraw(StatementIds ids, {String? by}) async => expect(
    await f.graphql<bool>(by ?? f.author, 'statementWithdraw', {
      'statementId': ids.statementId,
    }),
    isTrue,
  );

  /// Lets a score alone, and only in [context], make the two see each other.
  /// Call it before anyone reads.
  Future<void> score(String left, String right, String context) =>
      f.mcp.oauth.query(
        'INSERT INTO test_scores (viewer, peer, ctx) '
        'VALUES (@left, @right, @context), (@right, @left, @context)',
        {'left': left, 'right': right, 'context': context},
      );

  /// Fails unless [left] and [right] see each other, or do not, as [seen] says.
  Future<void> expectSeeEachOther(
    String left,
    String right, {
    required bool seen,
  }) async {
    for (final (viewer, peer) in [(left, right), (right, left)]) {
      expect(
        await getIt<PersonVisibilityRepositoryPort>().mutuallyVisiblePeerIds(
          viewerId: viewer,
          peerIds: [peer],
          context: '',
        ),
        seen ? {peer} : isEmpty,
        reason: 'whom $viewer sees',
      );
    }
  }

  // Requests.

  /// A Request of the viewer, unless it has another [author].
  Future<String> request({
    String title = rankedQuery,
    String description = '',
    String? author,
    bool discoverable = true,
    bool draft = false,
    String context = '',
  }) async {
    final id = await content.request(
      description,
      title: title,
      author: author,
      discoverable: discoverable,
      status: draft ? 3 : 0,
    );
    if (context.isNotEmpty) {
      await f.mcp.oauth.query(
        'UPDATE public.beacon SET context = @context WHERE id = @id',
        {'context': context, 'id': id},
      );
    }
    return id;
  }

  /// The stored forwards of [request], every column of them.
  Future<List<JsonObject>> edges(String request) async => [
    for (final row in await f.mcp.oauth.query(
      'SELECT to_jsonb(e) FROM public.beacon_forward_edge e '
      'WHERE beacon_id = @request',
      {'request': request},
    ))
      row.single! as JsonObject,
  ];

  Future<List<Object?>> recipients(String request) async => [
    for (final edge in await edges(request)) edge['recipient_id'],
  ];

  // Searching.

  Future<JsonObject> graphqlSearch(
    String query, {
    String? actor,
    String context = '',
    String? cursor,
  }) => f.graphql<JsonObject>(actor ?? f.viewer, 'fieldSearch', {
    'query': query,
    'context': context,
    'cursor': ?cursor,
  });

  Future<http.Response> sendSearch(
    String query, {
    String? actor,
    String context = '',
    String? cursor,
    int? limit,
    List<String> scopes = readOnlyScopes,
  }) => f.send(actor ?? f.viewer, searchTool, {
    'query': query,
    'context': context,
    'cursor': ?cursor,
    'limit': ?limit,
  }, scopes: scopes);

  Future<JsonObject> search(
    String query, {
    String? actor,
    String context = '',
    String? cursor,
    int? limit,
    List<String> scopes = readOnlyScopes,
  }) async => readToolOutput(
    await sendSearch(
      query,
      actor: actor,
      context: context,
      cursor: cursor,
      limit: limit,
      scopes: scopes,
    ),
  );

  /// Searches over both transports, compares them and returns the MCP result.
  Future<JsonObject> searchAsApp(
    String query, {
    String? actor,
    String context = '',
  }) async {
    final app = await graphqlSearch(query, actor: actor, context: context);
    final result = await search(query, actor: actor, context: context);
    expectSamePeople(result[peopleGroup], app[peopleGroup]);
    for (final group in [requestsGroup, postsGroup]) {
      expect(
        [for (final row in hits(result, group)) (row['id'], row['reason'])],
        [for (final row in hits(app, group)) (row['id'], row['reason'])],
        reason: group,
      );
    }
    for (final field in ['availability', 'emptyReason']) {
      expect(result[field], app[field], reason: field);
    }
    return result;
  }

  // Suggestions.

  Future<http.Response> sendSuggest(
    String request, {
    String? query,
    List<String> scopes = readOnlyScopes,
  }) => f.send(f.viewer, candidatesTool, {
    'request_id': request,
    'suggest': true,
    'query': ?query,
  }, scopes: scopes);

  Future<JsonObject> suggest(
    String request, {
    String? query,
    List<String> scopes = readOnlyScopes,
  }) async => _object(
    readToolOutput(
      await sendSuggest(request, query: query, scopes: scopes),
    )['suggestions'],
    'suggestions',
  );

  /// Suggests over both transports, compares them and returns the MCP result.
  Future<JsonObject> suggestAsApp(
    String request, {
    String? query,
    String context = '',
  }) async {
    final app = await f.graphql<JsonObject>(f.viewer, 'forwardSuggestions', {
      'beaconId': request,
      'query': ?query,
      'context': context,
    });
    final result = await suggest(request, query: query);
    expect(plain(result['query']), app['query']);
    expect(result['availability'], app['availability']);
    expectSamePeople(result[peopleGroup], app[peopleGroup]);
    return result;
  }

  /// The same people in the same order, each with the same fields as over
  /// GraphQL. The words of a quote are marked as untrusted, and always as those
  /// of somebody else: discovery leaves out what the caller wrote, so neither
  /// transport can quote the caller.
  void expectSamePeople(Object? actual, Object? graphql) {
    final rows = jsonRows(actual);
    final expected = jsonRows(graphql);
    expect(
      [for (final row in rows) row['id']],
      [for (final row in expected) row['id']],
    );
    for (final (i, like) in expected.indexed) {
      final row = rows[i];
      expect(row, contains('quote'));
      final quote = row['quote'] as JsonObject?;
      final original = like['quote'] as JsonObject?;
      expect(
        {
          ...comparable(row, like),
          'quote': quote == null || original == null
              ? quote
              : comparable(quote, original),
        },
        like,
      );
      if (quote != null) {
        expect(quote['authorId'], isNot(f.viewer));
        expect(
          quote['text'],
          readText(original!['text']! as String, by: 'other'),
        );
      }
    }
  }

  // Sharing.

  /// Shares with the viewer's confirmation, and returns the output.
  Future<JsonObject> share(
    String request,
    List<String> recipients, {
    String operation = 'share',
  }) => f.write(
    f.viewer,
    shareTool,
    operation,
    known: {'request_id': request, 'recipients': recipients},
    scopes: sharingScopes,
  );
}

/// An MCP person found by the statement [ids]. [text] is what it says.
Matcher isQuotedRow(
  String id,
  Object reason,
  StatementIds ids, {
  required String by,
  required String text,
  Object highlights = anything,
}) => allOf(
  isHit(id, reason),
  containsPair(
    'quote',
    allOf(
      containsPair('statementId', ids.statementId),
      containsPair('revisionId', ids.revisionId),
      containsPair('authorId', by),
      containsPair('text', readText(text, by: 'other')),
      containsPair('highlights', highlights),
    ),
  ),
);
