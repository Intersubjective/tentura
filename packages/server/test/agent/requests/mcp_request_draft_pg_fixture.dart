import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const requestDraftTool = 'tentura_request_draft';
const requestDiscardTool = 'tentura_request_discard';

// The two timing shapes BeaconCase stores (beacon_deadline_date_shape_ck): a
// start/end window, or a calendar deadline day with its reminder instant.
const windowTiming = {
  'start_at': '2027-03-06T09:00:00Z',
  'end_at': '2027-03-06T12:00:00Z',
};
const deadlineTiming = {
  'end_at': '2027-03-20T18:00:00Z',
  'deadline_date': '2027-03-20',
};

const draftRequirements = {
  'needs': ['transport', 'physical_help'],
  'primary_need': 'physical_help',
};

/// A complete Request draft: text, requirements and the given [timing].
JsonObject fullDraft({
  String title = 'Move the donated books',
  String description = 'Help take the boxes to the library and unload them.',
  JsonObject timing = deadlineTiming,
}) => {
  'title': title,
  'description': description,
  ...draftRequirements,
  ...timing,
};

/// Saves [fields] through `tentura_request_draft` and returns the request ID.
Future<String> saveDraft(
  RequestPgFixture data,
  String operation,
  JsonObject fields, {
  ConfirmationGrant? asGrant,
}) async {
  final result = expectApplied(
    await data.call(requestDraftTool, operation, fields, asGrant: asGrant),
  );
  final id = requireJsonMap(result['structuredContent'])['request_id'];
  expect(id, isA<String>().having((id) => id, 'request_id', isNotEmpty));
  return id! as String;
}

/// The stored Request fields, timing included, read straight from PostgreSQL.
Future<JsonObject> storedRequest(RequestPgFixture data, String id) async {
  final rows = await data.mcp.oauth.query(
    '''
SELECT id, user_id, title, description, needs, primary_need_slug, status,
       published_at, start_at, end_at, deadline_date::text AS deadline_date
FROM public.beacon WHERE id = @id
''',
    {'id': id},
  );
  expect(rows, hasLength(1), reason: 'No beacon row $id');
  return rows.single.toColumnMap();
}

Future<bool> requestRowExists(RequestPgFixture data, String id) async =>
    (await data.mcp.oauth.query(
      'SELECT 1 FROM public.beacon WHERE id = @id',
      {'id': id},
    )).isNotEmpty;

Future<List<String>> ownRequestIds(RequestPgFixture data) async {
  final rows = await data.mcp.oauth.query(
    'SELECT id FROM public.beacon WHERE user_id = @owner',
    {'owner': data.owner},
  );
  return [for (final row in rows) row.single! as String];
}

/// The row holds exactly the timing the agent supplied.
void expectStoredTiming(JsonObject row, JsonObject timing) {
  DateTime? instant(Object? value) =>
      value == null ? null : DateTime.parse(value as String).toUtc();
  expect(
    {
      'start_at': (row['start_at'] as DateTime?)?.toUtc(),
      'end_at': (row['end_at'] as DateTime?)?.toUtc(),
      'deadline_date': row['deadline_date'],
    },
    {
      'start_at': instant(timing['start_at']),
      'end_at': instant(timing['end_at']),
      'deadline_date': timing['deadline_date'],
    },
  );
}

void expectStoredRequirements(JsonObject row, JsonObject requirements) {
  expect(
    (row['needs']! as String).split(','),
    unorderedEquals(requirements['needs']! as List<Object?>),
  );
  expect(row['primary_need_slug'], requirements['primary_need']);
}

/// A `tentura.read` token for [user], independent of the agent's write grant.
Future<String> readToken(RequestPgFixture data, String user) =>
    PeopleReadPgFixture(data.mcp).token(user);

Future<String> createPerson(RequestPgFixture data, String name) =>
    PeopleReadPgFixture(data.mcp).createUser(name);

Future<http.Response> readTool(
  RequestPgFixture data,
  String token,
  String tool,
  JsonObject arguments,
) => callPeopleReadTool(data.mcp, token, tool, arguments);

/// Every ID [tool] lists for [arguments] across all its pages.
Future<List<Object?>> listedIds(
  RequestPgFixture data,
  String token,
  String tool,
  JsonObject arguments,
) async {
  final seen = <Object?>[];
  String? cursor;
  for (var page = 0; page < 20; page++) {
    final output = readToolOutput(
      await readTool(data, token, tool, {...arguments, 'cursor': ?cursor}),
    );
    seen.addAll(jsonRows(output['items']).map((row) => row['id']));
    cursor = output['nextCursor'] as String?;
    if (cursor == null) return seen;
  }
  fail('$tool never returned a null nextCursor');
}

Future<List<Object?>> searchIds(
  RequestPgFixture data,
  String token,
  JsonObject arguments,
) => listedIds(data, token, 'tentura_request_search', arguments);

/// The tool refused the call. An unregistered tool is not a refusal of it.
Object? refusalOf(http.Response response) {
  final envelope = requireJsonMap(jsonDecode(response.body));
  if (envelope['error'] case final Object error) {
    expect(
      error,
      isNot(containsPair('message', 'Unknown tool')),
      reason: response.body,
    );
    return {'error': error};
  }
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  return {'refusal': result['structuredContent']};
}

/// Every key named [key] anywhere in [value], however deeply nested.
bool _containsKey(Object? value, String key) => switch (value) {
  final Map<Object?, Object?> map =>
    map.containsKey(key) || map.values.any((v) => _containsKey(v, key)),
  final List<Object?> list => list.any((v) => _containsKey(v, key)),
  _ => false,
};

/// Refused, and no request ID is handed back for a draft that was not saved:
/// not in a tool result, its text content, nor a JSON-RPC error payload.
void expectRefusedWithoutRequestId(http.Response response) {
  refusalOf(response);
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(
    _containsKey(envelope, 'request_id'),
    isFalse,
    reason: response.body,
  );
  final result = envelope['result'];
  if (result is Map<String, Object?>) {
    for (final part in jsonRows(result['content'] ?? const <Object?>[])) {
      final text = part['text'];
      if (text is String && text.trimLeft().startsWith('{')) {
        expect(
          _containsKey(jsonDecode(text), 'request_id'),
          isFalse,
          reason: response.body,
        );
      }
    }
  }
}

/// The stable shape of a refusal: whether it is a JSON-RPC error or a tool
/// error, and its machine-readable code. Free message text is left out, so a
/// message that echoes the requested ID does not make two refusals differ.
Object? refusalCodeOf(http.Response response) {
  final envelope = requireJsonMap(jsonDecode(response.body));
  if (envelope['error'] case final Map<String, Object?> error) {
    expect(
      error,
      isNot(containsPair('message', 'Unknown tool')),
      reason: response.body,
    );
    final data = error['data'];
    return {
      'error': error['code'],
      'code': data is Map<String, Object?> ? data['code'] : null,
    };
  }
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  final content = result['structuredContent'];
  return {
    'isError': true,
    'code': content is Map<String, Object?> ? content['code'] : null,
  };
}

/// [reader] is refused [id] through `tentura_request_get` exactly as for a
/// Request ID that does not exist (same refusal kind and code).
Future<void> expectReadLikeMissing(
  RequestPgFixture data,
  String reader,
  String id,
) async {
  Future<Object?> get(String requestId) async => refusalCodeOf(
    await readTool(data, reader, 'tentura_request_get', {
      'request_id': requestId,
    }),
  );
  expect(await get(id), await get(generateId('B')));
}

/// The author's `tentura_request_state` with `expand: [timing]` returns
/// exactly the [timing] the agent supplied, as
/// `timing.startAt/endAt/deadlineDate`. (`tentura_request_get` keeps its
/// frozen B01 input schema; sections such as timing live on the state read.)
Future<JsonObject> expectPreviewTiming(
  RequestPgFixture data,
  String id,
  JsonObject timing,
) async {
  final preview = readToolOutput(
    await readTool(
      data,
      await readToken(data, data.owner),
      'tentura_request_state',
      {
        'request_id': id,
        'expand': ['timing'],
      },
    ),
  );
  expect(preview['id'], id);
  DateTime? instant(Object? value) =>
      value == null ? null : DateTime.parse(value as String).toUtc();
  expect(preview['timing'], isA<Map<String, Object?>>(), reason: '$preview');
  final shown = preview['timing']! as JsonObject;
  expect(
    {
      'startAt': instant(shown['startAt']),
      'endAt': instant(shown['endAt']),
      'deadlineDate': shown['deadlineDate'],
    },
    {
      'startAt': instant(timing['start_at']),
      'endAt': instant(timing['end_at']),
      'deadlineDate': timing['deadline_date'],
    },
  );
  return preview;
}

/// The visible text of a read field, whether plain or an authored envelope.
Object? readTextOf(Object? field) =>
    field is Map<String, Object?> ? field['text'] : field;
