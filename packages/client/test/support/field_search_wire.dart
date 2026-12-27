// The Field and its search on the fake server of `statement_app_harness.dart`:
// raw GraphQL answers, keyed by the query and cursor the client sent.

import 'dart:async';
import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/domain/entity/profile.dart';

import 'constellation_field_wire_fixture.dart';
import 'statement_app_harness.dart';

typedef FieldSearchCall = ({
  String account,
  String query,
  String context,
  String? cursor,
});

/// A GraphQL error as the server sends it, with its string or numeric code.
final class SearchRefusal implements Exception {
  const SearchRefusal(this.code);

  /// The rows moved between two pages; the search starts over.
  static const stale = SearchRefusal('STALE_REVISION');

  /// Any other failure of the server.
  static const ordinary = SearchRefusal('1500');

  final String code;
}

/// What the server says to one search, now or later; it may throw a
/// [SearchRefusal].
typedef SearchAnswer = FutureOr<Map<String, Object?>> Function();

/// Serves the Field of the signed-in account and answers its searches.
class FieldSearchServer {
  FieldSearchServer(StatementPeer peer) {
    peer
      ..intercept = _respond
      ..surroundings.addAll({
        'constellationField': _field,
        'constellationTagMagnets': const <Object?>[],
        'fieldHiddenItems': const <Object?>[],
        'personNoteSearch': const <Object?>[],
      });
  }

  static const context = 'field-context';

  /// People on the map of every account.
  Map<String, String> contacts = {};

  final calls = <FieldSearchCall>[];
  int fieldReads = 0;

  final _answers = <(String, String?), SearchAnswer>{};
  final _gates = <Completer<void>>[];

  /// What the next searches for [query] with [cursor] are answered.
  void answer(String query, SearchAnswer answer, {String? cursor}) =>
      _answers[(query, cursor)] = answer;

  /// Like [answer], but the answer leaves the server when the returned gate
  /// is completed.
  Completer<void> hold(String query, SearchAnswer answer, {String? cursor}) {
    final gate = Completer<void>();
    _gates.add(gate);
    this.answer(query, () async {
      await gate.future;
      return answer();
    }, cursor: cursor);
    return gate;
  }

  /// Lets every answer go that is still held back.
  void releaseAll() {
    for (final gate in _gates) {
      if (!gate.isCompleted) gate.complete();
    }
  }

  List<FieldSearchCall> callsWith(String query, {String? cursor}) => [
    for (final call in calls)
      if (call.query == query && call.cursor == cursor) call,
  ];

  Object? _field(String account) {
    fieldReads++;
    final wire =
        constellationFieldWire(
              now: DateTime.utc(2026, 12, 20, 12),
              viewerId: account,
              phantoms: const [],
              contacts: contacts,
            )['constellationField']!
            as Map<String, dynamic>;
    return {...wire, 'context': context};
  }

  Future<http.Response?> _respond(http.Request request) async {
    if (!request.url.path.endsWith('/graphql') || request.body.isEmpty) {
      return null;
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final variables =
        (payload['variables'] as Map<String, dynamic>?) ?? const {};
    final field = parseString(payload['query'] as String).definitions
        .whereType<OperationDefinitionNode>()
        .expand((op) => op.selectionSet.selections)
        .whereType<FieldNode>()
        .where((node) => node.name.value == 'fieldSearch')
        .firstOrNull;
    if (field == null) return null;
    final args = {
      for (final argument in field.arguments)
        argument.name.value: switch (argument.value) {
          VariableNode(:final name) => variables[name.value],
          _ => null,
        },
    };
    final call = (
      account: (request.headers['authorization'] ?? '').replaceFirst(
        'Bearer token-',
        '',
      ),
      query: args['query']! as String,
      context: args['context']! as String,
      cursor: args['cursor'] as String?,
    );
    calls.add(call);
    Map<String, Object?> body;
    try {
      final answer = _answers[(call.query, call.cursor)];
      body = {
        'data': {
          '__typename': 'Query',
          (field.alias ?? field.name).value: answer == null
              ? searchAnswer(emptyReason: 'noMatches')
              : await answer(),
        },
      };
    } on SearchRefusal catch (refusal) {
      body = {
        'data': null,
        'errors': [
          {
            'message': 'refused',
            'extensions': {'code': refusal.code},
          },
        ],
      };
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

Map<String, Object?> searchAnswer({
  List<Map<String, Object?>> people = const [],
  List<Map<String, Object?>> requests = const [],
  List<Map<String, Object?>> posts = const [],
  String availability = 'ready',
  String? emptyReason,
  String? nextCursor,
}) => {
  '__typename': 'v2_FieldSearchResult',
  'people': people,
  'requests': requests,
  'posts': posts,
  'availability': availability,
  'emptyReason': emptyReason,
  'nextCursor': nextCursor,
};

/// [ranges] are half-open UTF-16 offsets into [text].
Map<String, Object?> searchQuote(
  Profile author,
  String text, [
  List<(int, int)> ranges = const [],
]) => {
  '__typename': 'v2_FieldSearchQuote',
  'statementId': 'S-${author.id}',
  'revisionId': 'R-${author.id}',
  'authorId': author.id,
  'text': text,
  'highlights': [
    for (final (start, end) in ranges)
      {
        '__typename': 'v2_FieldSearchHighlight',
        'start': start,
        'end': end,
        'kind': 'keyword',
      },
  ],
};

Map<String, Object?> searchPerson(
  Profile person, {
  String reason = 'keyword',
  Map<String, Object?>? quote,
}) => {
  '__typename': 'v2_FieldSearchPerson',
  'id': person.id,
  'displayName': person.displayName,
  'handle': null,
  'reason': reason,
  'quote': quote,
};

Map<String, Object?> searchRequest(
  String id,
  String title, {
  String reason = 'direct',
  Profile author = alex,
}) => {
  '__typename': 'v2_FieldSearchRequest',
  'id': id,
  'authorId': author.id,
  'title': title,
  'status': 0,
  'hidden': false,
  'lastActivityAt': '2026-12-19T10:00:00.000Z',
  'reason': reason,
};

Map<String, Object?> searchPost(
  String id,
  String excerpt, {
  String reason = 'direct',
  Profile author = alex,
}) => {
  '__typename': 'v2_FieldSearchPost',
  'id': id,
  'authorId': author.id,
  'rootExcerpt': excerpt,
  'status': 0,
  'hidden': false,
  'lastActivityAt': '2026-12-19T10:00:00.000Z',
  'expiresAt': null,
  'reason': reason,
};
