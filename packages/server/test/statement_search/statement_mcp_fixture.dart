import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart' show QueryMode;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/authorize/oauth_authorize_pg_fixture.dart'
    show authorizeScopes;
import '../agent/grants/agent_grants_pg_fixture.dart';
import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';
import '../agent/mcp/mcp_tool_error_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../agent/token/oauth_token_pg_fixture.dart';
import '../support/field_search_api.dart' show selectEveryFieldOf;

const ownTool = 'tentura_statements_own';
const sharedRequestsTool = 'tentura_statement_shared_requests';
const reviewsTool = 'tentura_statement_reviews';
const responseTool = 'tentura_statement_response';
const personStatementsTool = 'tentura_person_statements';
const promptTool = 'tentura_feedback_prompt';
const statementReads = [
  ownTool,
  sharedRequestsTool,
  reviewsTool,
  responseTool,
  personStatementsTool,
  promptTool,
];

const submitTool = 'tentura_statement_submit';
const editTool = 'tentura_statement_edit';
const withdrawTool = 'tentura_statement_withdraw';
const removeTool = 'tentura_statement_remove';
const reportTool = 'tentura_statement_report';
const statementWrites = [
  submitTool,
  editTool,
  withdrawTool,
  removeTool,
  reportTool,
];

const laterTool = 'tentura_feedback_prompt_later';
const dismissTool = 'tentura_feedback_prompt_dismiss';
const undoTool = 'tentura_feedback_prompt_undo';
const promptActions = [laterTool, dismissTool, undoTool];

const readOnlyScopes = ['tentura.read'];
const statementScopes = ['tentura.read', 'people.write'];
const allScopes = authorizeScopes;

/// The refusal for a hidden or unknown ID over GraphQL.
const gqlNotFound = '1002';

/// Longer than the pause between two submissions about the same person.
const submissionPause = Duration(days: 7, minutes: 1);

const _attributed =
    'statementId revisionId authorId subjectId text requestId requestTitle';
const _receipt =
    '{ statementId revisionId subjectId receipt submittedAt expiresAt }';

/// The selection of each GraphQL operation; empty for a scalar result. Any
/// other query selects every field that the server declares.
const _selections = {
  'statementSubmit': _receipt,
  'statementPublish': _receipt,
  'statementDecide': '',
  'statementWithdraw': '',
  'statementReport': '',
  'statementResponseReport': '',
  'statementOwnList':
      '{ statementId revisionId subjectId text status submittedAt expiresAt '
      'requestId requestTitle }',
  'statementSharedRequests': '{ id title }',
  'statementReviewList': '{ $_attributed decision }',
  'statementReviewDetail': '{ $_attributed decision }',
  'statementResponseDetail': '{ revisionId subjectId text decision note }',
  'statementProfileList': '{ $_attributed }',
  'feedbackPromptDetail':
      '{ collaborators { userId displayName imageId submitted } }',
  'attentionFeed': '{ page { items { id presentationKey } } }',
};
const _mutations = {
  'statementSubmit',
  'statementPublish',
  'statementDecide',
  'statementWithdraw',
  'statementReport',
  'statementResponseReport',
};

String statementOf(JsonObject row) => row['statementId']! as String;
String revisionOf(JsonObject row) => row['revisionId']! as String;

/// The plain value of a field, whether or not it is wrapped as untrusted text.
Object? plain(Object? value) =>
    value is JsonObject && value.containsKey('untrusted')
    ? value['text']
    : value;

/// The fields of an MCP [row] that the GraphQL row [like] has, as plain
/// values. An absent field equals GraphQL null, and a linked Request may be
/// nested or flat.
JsonObject comparable(JsonObject row, JsonObject like) {
  final request = row['request'];
  final flat = {
    ...row,
    if (request is JsonObject) ...{
      'requestId': request['id'],
      'requestTitle': request['title'],
    },
  };
  return {for (final key in like.keys) key: plain(flat[key])};
}

/// The rows of a read that returns one list, whatever the list is called.
List<JsonObject> rowsOf(JsonObject output) {
  final lists = output.values.whereType<List<Object?>>();
  expect(lists, hasLength(1), reason: 'Expected one list: $output');
  return jsonRows(lists.single);
}

void expectSameRows(JsonObject output, List<JsonObject> graphql) {
  final actual = rowsOf(output);
  expect(actual, hasLength(graphql.length), reason: '$output');
  for (final (index, row) in graphql.indexed) {
    expect(comparable(actual[index], row), row);
  }
}

/// Every string in decoded JSON.
Iterable<String> stringsIn(Object? json) => switch (json) {
  final JsonObject object => object.values.expand(stringsIn),
  final List<Object?> list => list.expand(stringsIn),
  final String value => [value],
  _ => const [],
};

JsonObject? _refusal(http.Response response) {
  if (response.statusCode != 200) return null;
  final result = (jsonDecode(response.body) as JsonObject)['result'];
  if (result case {'isError': true}) {
    return toolErrorDetails(result as JsonObject);
  }
  return null;
}

/// Refused for good: not a request to confirm, and not a lost confirmation.
void expectRefused(http.Response response) {
  final details = _refusal(response);
  if (details == null) {
    expectMcpError(response, -32602);
    return;
  }
  expect(
    details['code'],
    isNot(
      anyOf(
        'confirmation_required',
        'confirmation_refused',
        'operation_in_progress',
      ),
    ),
    reason: response.body,
  );
}

JsonObject expectCode(http.Response response, String code) {
  final details = _refusal(response);
  expect(details, isNotNull, reason: 'Expected $code: ${response.body}');
  expect(details!['code'], code, reason: response.body);
  return details;
}

/// People who talk to the production GraphQL and MCP routes of one server.
final class StatementMcpFixture {
  StatementMcpFixture(this.mcp);

  final McpPgFixture mcp;
  late final String author;
  late final String subject;
  late final String viewer;
  late final String stranger;

  static const names = [
    'VeronikaSkylark',
    'BeatriceJasper',
    'CecilyOchre',
    'DorianUmber',
  ];

  /// The time of every request. It stands still unless a test moves it.
  DateTime now = DateTime.timestamp();

  /// Every tools/call response so far, for a search of the whole session.
  final transcript = <({String actor, String tool, String body})>[];

  final _jwts = <String, String>{};
  final _tokens = <(String, String), String>{};
  final _schemas = <String, JsonObject>{};
  var _serial = 0;

  PeopleReadPgFixture get people => PeopleReadPgFixture(mcp);

  /// The author, the subject and the viewer see each other. Nobody sees the
  /// stranger.
  static Future<StatementMcpFixture> create(McpPgFixture mcp) async {
    final f = StatementMcpFixture(mcp);
    f.author = await f.people.createUser(names[0]);
    f.subject = await f.people.createUser(names[1]);
    f.viewer = await f.people.createUser(names[2]);
    f.stranger = await f.people.createUser(names[3]);
    await f.trust(f.author, f.subject);
    await f.trust(f.author, f.viewer);
    await f.trust(f.subject, f.viewer);
    return f;
  }

  void advance(Duration delta) {
    now = now.add(delta);
    // A session token does not outlive a jump of this size.
    if (delta >= const Duration(minutes: 5)) _jwts.clear();
  }

  Future<T> _at<T>(Future<T> Function() action) =>
      withClock(Clock.fixed(now), action);

  // Visibility.

  Future<void> trust(String left, String right) async {
    await people.voteFor(left, right);
    await people.voteFor(right, left);
  }

  Future<void> disconnect(String left, String right) => mcp.oauth.query(
    'DELETE FROM public.vote_user WHERE (subject = @left AND object = @right) '
    'OR (subject = @right AND object = @left)',
    {'left': left, 'right': right},
  );

  Future<void> block(String from, String to) => mcp.oauth.query(
    'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
    'VALUES (@from, @to, @to)',
    {'from': from, 'to': to},
  );

  Future<void> unblock(String from, String to) => mcp.oauth.query(
    'DELETE FROM public.user_block '
    'WHERE blocker_id = @from AND blocked_id = @to',
    {'from': from, 'to': to},
  );

  // GraphQL, as the signed-in app.

  Future<JsonObject> graphqlBody(
    String actor,
    String operation, [
    JsonObject arguments = const {},
  ]) => _at(
    () async => mcp.graphqlBody(
      _jwts[actor] ??= await mcp.humanJwt(user: actor),
      document(operation, arguments),
    ),
  );

  static String document(String operation, JsonObject arguments) {
    final passed = [
      for (final MapEntry(:key, :value) in arguments.entries)
        '$key: ${jsonEncode(value)}',
    ].join(', ');
    return '${_mutations.contains(operation) ? 'mutation' : 'query'} '
        '{ $operation${passed.isEmpty ? '' : '($passed)'} '
        '${_selections[operation] ?? selectEveryFieldOf(operation)} }';
  }

  Future<T> graphql<T extends Object>(
    String actor,
    String operation, [
    JsonObject arguments = const {},
  ]) async {
    final body = await graphqlBody(actor, operation, arguments);
    expect(body['errors'], isNull, reason: '$operation: $body');
    final result = (body['data']! as JsonObject)[operation];
    expect(result, isA<T>(), reason: operation);
    return result! as T;
  }

  Future<List<JsonObject>> graphqlRows(
    String actor,
    String operation, [
    JsonObject arguments = const {},
  ]) async =>
      jsonRows(await graphql<List<Object?>>(actor, operation, arguments));

  Future<void> graphqlNotFound(
    String actor,
    String operation,
    JsonObject arguments,
  ) async {
    final body = await graphqlBody(actor, operation, arguments);
    final errors = jsonRows(body['errors']);
    expect(
      errors.single['extensions'],
      containsPair('code', gqlNotFound),
      reason: '$operation: $body',
    );
  }

  Future<JsonObject> appSubmit(
    String text, {
    String? from,
    String? about,
    String? request,
  }) => graphql<JsonObject>(from ?? author, 'statementSubmit', {
    'subjectId': about ?? subject,
    'text': text,
    'submissionKey': 'app-${++_serial}',
    'requestId': ?request,
  });

  Future<JsonObject> appPublish(String actor, String text) =>
      graphql<JsonObject>(actor, 'statementPublish', {
        'text': text,
        'submissionKey': 'app-${++_serial}',
      });

  Future<void> appDecide(
    JsonObject row, {
    String? by,
    String decision = 'approved',
    String? note,
  }) async => expect(
    await graphql<bool>(by ?? subject, 'statementDecide', {
      'revisionId': revisionOf(row),
      'decision': decision,
      'note': ?note,
    }),
    isTrue,
  );

  Future<JsonObject> appApproved(
    String text, {
    String? from,
    String? about,
    String? request,
    String? note,
  }) async {
    final row = await appSubmit(
      text,
      from: from,
      about: about,
      request: request,
    );
    await appDecide(row, by: about, note: note);
    return row;
  }

  Future<List<JsonObject>> appOwn([String? actor]) =>
      graphqlRows(actor ?? author, 'statementOwnList');
  Future<List<JsonObject>> appReviews([String? actor]) =>
      graphqlRows(actor ?? subject, 'statementReviewList');
  Future<List<JsonObject>> appProfile({String? by, String? about}) =>
      graphqlRows(by ?? viewer, 'statementProfileList', {
        'subjectId': about ?? subject,
      });

  Future<JsonObject> appReview(JsonObject row) => graphql<JsonObject>(
    subject,
    'statementReviewDetail',
    {'revisionId': revisionOf(row)},
  );

  // MCP, as the assistant of [actor].

  Future<String> token(
    String actor, [
    List<String> scopes = statementScopes,
  ]) async => _tokens[(actor, scopes.join(' '))] ??= await people.token(
    actor,
    scopes: scopes,
  );

  Future<String> grantOf(
    String actor, [
    List<String> scopes = statementScopes,
  ]) async => (await mcp.oauth.lookupAccess(
    await token(actor, scopes),
  ))!.grant.consent.id;

  Future<Map<String, JsonObject>> tools(
    String actor, [
    List<String> scopes = statementScopes,
  ]) async => {
    for (final tool in listedMcpTools(
      await listMcpTools(mcp.probe, await token(actor, scopes)),
    ))
      tool['name']! as String: tool,
  };

  /// The arguments of [tool]: [known] ones, and [id] as the one other ID that
  /// its published schema asks for.
  Future<JsonObject> input(
    String actor,
    String tool, {
    String? id,
    JsonObject known = const {},
  }) async {
    if (!_schemas.containsKey(tool)) {
      final listed = (await tools(actor, allScopes))[tool];
      expect(listed, isNotNull, reason: 'tools/list does not offer $tool');
      _schemas[tool] = listed!['inputSchema']! as JsonObject;
    }
    if (id == null) return known;
    final schema = _schemas[tool]!;
    bool open(String field) =>
        !known.containsKey(field) &&
        !const {'operation_id', 'request_id', 'confirm'}.contains(field);
    final required = ((schema['required'] as List<Object?>?) ?? const [])
        .cast<String>()
        .where(open);
    final optional = ((schema['properties'] as JsonObject?) ?? const {}).keys
        .where((field) => open(field) && field.endsWith('_id'));
    final field = required.isEmpty ? optional.firstOrNull : required.single;
    return {...known, ?field: id};
  }

  Future<http.Response> send(
    String actor,
    String tool,
    JsonObject arguments, {
    List<String> scopes = statementScopes,
    String? bearer,
  }) async {
    final credential = bearer ?? await token(actor, scopes);
    final response = await _at(
      () => mcp.probe.post(
        'tools/call',
        token: credential,
        revision: legacyRevision,
        params: {'name': tool, 'arguments': arguments},
      ),
    );
    transcript.add((actor: actor, tool: tool, body: response.body));
    return response;
  }

  Future<http.Response> request(
    String actor,
    String tool, {
    String? id,
    JsonObject known = const {},
    List<String> scopes = statementScopes,
  }) async => send(
    actor,
    tool,
    await input(actor, tool, id: id, known: known),
    scopes: scopes,
  );

  Future<JsonObject> read(
    String actor,
    String tool, {
    String? id,
    JsonObject known = const {},
    List<String> scopes = statementScopes,
  }) async => readToolOutput(
    await request(actor, tool, id: id, known: known, scopes: scopes),
  );

  /// Calls a write, and confirms it if the server asks for that.
  Future<http.Response> attempt(
    String actor,
    String tool,
    String operation, {
    String? id,
    JsonObject known = const {},
    List<String> scopes = statementScopes,
  }) async {
    final arguments = {
      'operation_id': operation,
      ...await input(actor, tool, id: id, known: known),
    };
    final first = await send(actor, tool, arguments, scopes: scopes);
    if (_refusal(first)?['code'] != 'confirmation_required') return first;
    return send(actor, tool, {
      ...arguments,
      'confirm': true,
    }, scopes: scopes);
  }

  Future<JsonObject> write(
    String actor,
    String tool,
    String operation, {
    String? id,
    JsonObject known = const {},
    List<String> scopes = statementScopes,
  }) async {
    final response = await attempt(
      actor,
      tool,
      operation,
      id: id,
      known: known,
      scopes: scopes,
    );
    final result = requireResult(response);
    expect(
      result['isError'],
      isNot(true),
      reason: '$tool: ${response.body}',
    );
    return result['structuredContent']! as JsonObject;
  }

  /// The review items in `tentura_attention`, once they are old enough for a
  /// window of that tool to include them.
  Future<List<JsonObject>> attention(String actor) async {
    await graphql<JsonObject>(actor, 'attentionFeed', const {
      'view': 'all',
    });
    await mcp.oauth.query(
      'UPDATE public.notification_outbox '
      "SET created_at = created_at - interval '1 minute' "
      'WHERE account_id = @actor '
      "AND created_at > now() - interval '30 seconds'",
      {'actor': actor},
    );
    final page = await read(actor, 'tentura_attention');
    return [
      ...jsonRows(page['changes']),
      ...jsonRows(page['outstanding']),
    ];
  }

  // Storage.

  /// Every stored statement, revision, decision, note, report and prompt
  /// action, and what counts against the submission limits.
  Future<Map<String, List<String>>> stored() async => {
    for (final table in const [
      'attributed_statement',
      'statement_revision',
      'statement_decision',
      'statement_response',
      'statement_report_copy',
      'statement_reservation',
      'complaint',
      'feedback_prompt_action',
    ])
      table: await rowsIn(table),
  };

  Future<List<String>> rowsIn(String name) async => [
    for (final row in await mcp.oauth.query(
      'SELECT to_jsonb(t)::text FROM public."$name" t ORDER BY 1',
    ))
      row.single! as String,
  ];

  /// The rows of [table] that are not in [before].
  Future<List<JsonObject>> addedTo(
    String table,
    Map<String, List<String>> before,
  ) async => [
    for (final row in await rowsIn(table))
      if (!before[table]!.contains(row)) jsonDecode(row) as JsonObject,
  ];

  /// The outward budget that the grants of all people have used.
  Future<int> budget() async =>
      (await mcp.oauth.query(
            'SELECT coalesce(sum(units), 0)::int '
            'FROM public.agent_budget_usage',
          )).single.single!
          as int;

  // Requests.

  /// An open Request owned by [owner] with [participants].
  Future<String> openRequest(
    String title, {
    required String owner,
    required List<String> participants,
  }) async {
    final id = await people.createRequest(owner, title);
    for (final person in participants) {
      await participate(id, person);
    }
    return id;
  }

  Future<void> participate(String request, String person) => mcp.oauth.query(
    'INSERT INTO public.beacon_participant '
    '(beacon_id, user_id, role, room_access) '
    'VALUES (@id, @person, ${BeaconParticipantRoleBits.helper}, '
    '${RoomAccessBits.admitted})',
    {'id': request, 'person': person},
  );

  /// Finalizes a Request of the author in which the subject and the viewer
  /// helped, and returns the author's feedback card.
  Future<({String card, String request})> finishedRequest() async {
    final known = (await cards(author)).toSet();
    final request = generateId('B');
    await mcp.oauth.writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$request', '$author', 'Archive restoration', '', ${BeaconKind.request.value}, ${BeaconStatus.reviewOpen.smallintValue}, false, now());
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$request', '$subject', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted}),
       ('$request', '$viewer', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted});
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$request', 1, 0, now() - interval '3 days', now() + interval '4 days');
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES ('$request', 1, '$subject', true), ('$request', 1, '$viewer', true);
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$request', '$subject', 1), ('$request', '$viewer', 1)
''', queryMode: QueryMode.simple);
    await getIt<ClosureCase>().closeNow(
      authorId: author,
      beaconId: request,
      expectedEpoch: 1,
    );
    final card = (await cards(author)).toSet().difference(known);
    expect(card, hasLength(1), reason: 'The app shows one new feedback card');
    return (card: card.single, request: request);
  }

  /// The feedback cards that the app lists for [actor] now.
  Future<List<String>> cards(String actor) async {
    final feed = await graphql<JsonObject>(actor, 'attentionFeed', const {
      'view': 'all',
      'surface': 'activity',
    });
    return [
      for (final item in jsonRows((feed['page']! as JsonObject)['items']))
        if (item['presentationKey'] == 'feedback_prompt') item['id']! as String,
    ];
  }

  /// Every log record and print that [action] causes, at every level.
  static Future<String> logsOf(Future<void> Function() action) async {
    final lines = <String>[];
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final records = Logger.root.onRecord.listen(
      (r) => lines.add('${r.message} ${r.object} ${r.error} ${r.stackTrace}'),
    );
    try {
      await runZoned(
        action,
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
    } finally {
      Logger.root.level = level;
      await records.cancel();
    }
    return lines.join('\n');
  }
}
