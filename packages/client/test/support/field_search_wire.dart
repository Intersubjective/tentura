// The Field and its search on the fake server of `statement_app_harness.dart`:
// raw GraphQL answers, keyed by the query and cursor the client sent.

import 'dart:async';
import 'dart:convert';

import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/domain/entity/profile.dart';

import 'constellation_field_wire_fixture.dart';
import 'field_dashboard_wire.dart';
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
    peer.intercept = _respond;
    installDashboardPeer(peer, () => parts);
    peer.surroundings
      ..addAll({
        'constellationField': _field,
        'constellationTagMagnets': const <Object?>[],
        'fieldHiddenItems': const <Object?>[],
        'personNoteSearch': const <Object?>[],
        'personFieldItems': personFieldItems(),
        'personSharedContexts': const <Object?>[],
        'fieldHide': true,
        'fieldUnhide': true,
      })
      // A caller may already have a server for person writes.
      ..putIfAbsent('phantomCreate', () => _create)
      ..putIfAbsent('phantomInviteEnsure', () => 'invite-code');
  }

  static const context = 'field-context';
  static const createdPersonId = 'Pnewperson001';
  static final _now = DateTime.utc(2026, 12, 20, 12);

  /// Placeholders already visible on the Field.
  final placeholders = <String, String>{};

  /// A saved contact may not be present in the returned Field projection.
  bool includeCreatedPeople = true;
  int? createRefusalCode;
  final creates = <Map<String, dynamic>>[];
  int get inviteWrites =>
      mutations.where((root) => root == 'phantomInviteEnsure').length;

  final _createdPeople = <String, String>{};
  Completer<void>? _createGate;

  Completer<void> holdCreate() {
    final gate = Completer<void>();
    _gates.add(gate);
    return _createGate = gate;
  }

  Future<Object?> _create(PeerRequest request) async {
    creates.add(request.variables);
    if (_createGate case final gate?) await gate.future;
    if (createRefusalCode case final code?) throw PeerRejection(code);
    final id = _createdPeople.isEmpty
        ? createdPersonId
        : 'Pextra${_createdPeople.length}';
    _createdPeople[id] = request.variables['name']! as String;
    return id;
  }

  /// People on the map of every account.
  Map<String, String> contacts = {};

  /// Parts of the Field, such as `requests`, that replace the empty ones.
  Map<String, Object?> parts = {};

  /// What each read of the Field asked for, in order.
  final fieldVariables = <Map<String, dynamic>>[];

  /// Every root field of every mutation the client sent, in order.
  final mutations = <String>[];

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
              now: _now,
              viewerId: account,
              phantoms: [
                for (final entry in {
                  ...placeholders,
                  if (includeCreatedPeople) ..._createdPeople,
                }.entries)
                  constellationPhantomWire(entry.key, entry.value, now: _now),
              ],
              contacts: contacts,
            )['constellationField']!
            as Map<String, dynamic>;
    return {...wire, 'context': context, ...parts};
  }

  Future<http.Response?> _respond(http.Request request) async {
    if (!request.url.path.endsWith('/graphql') || request.body.isEmpty) {
      return null;
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final variables =
        (payload['variables'] as Map<String, dynamic>?) ?? const {};
    final operations = parseString(
      payload['query'] as String,
    ).definitions.whereType<OperationDefinitionNode>();
    mutations.addAll([
      for (final operation in operations)
        // One document may define several and names the one to run.
        if (operation.type == OperationType.mutation &&
            operation.name?.value == payload['operationName'])
          for (final node
              in operation.selectionSet.selections.whereType<FieldNode>())
            if (node.name.value != '__typename') node.name.value,
    ]);
    if (payload['operationName'] == 'ConstellationFieldFetch') {
      fieldVariables.add(variables);
    }
    final field = operations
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

/// The Requests and Posts of one person, all of them active.
Map<String, Object?> personFieldItems([
  List<Map<String, Object?>> items = const [],
]) => {
  '__typename': 'v2_PersonFieldItemsPage',
  'items': items,
  'nextCursor': null,
  'counts': {
    '__typename': 'v2_PersonFieldCounts',
    'active': items.length,
    'closed': 0,
    'hidden': 0,
  },
};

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
  bool hidden = false,
}) => {
  '__typename': 'v2_FieldSearchRequest',
  'id': id,
  'authorId': author.id,
  'title': title,
  'status': 0,
  'hidden': hidden,
  'lastActivityAt': '2026-12-19T10:00:00.000Z',
  'reason': reason,
};

Map<String, Object?> searchPost(
  String id,
  String excerpt, {
  String reason = 'direct',
  Profile author = alex,
  bool hidden = false,
}) => {
  '__typename': 'v2_FieldSearchPost',
  'id': id,
  'authorId': author.id,
  'rootExcerpt': excerpt,
  'status': 0,
  'hidden': hidden,
  'lastActivityAt': '2026-12-19T10:00:00.000Z',
  'expiresAt': null,
  'reason': reason,
};

/// A Request on the Field itself.
Map<String, Object?> fieldRequest(
  String id,
  String title, {
  Profile author = alex,
  List<String> needs = const [],
  String? primaryNeed,
  int status = 0,
  String? address,
  String? endAt,
  String lastActivityAt = '2026-12-19T10:00:00.000Z',
}) => {
  '__typename': 'v2_ConstellationRequest',
  'id': id,
  'authorId': author.id,
  'title': title,
  'status': status,
  'needs': needs,
  'primaryNeedSlug': primaryNeed,
  'endAt': endAt,
  'addressLabel': address,
  'lastActivityAt': lastActivityAt,
  'hasCoordinates': false,
  'isMine': false,
  'viewerHasActiveHelpOffer': false,
  'viewerIsRoomParticipant': false,
  'viewerHasForwardEdge': false,
  'helpOfferCount': 0,
  'coverSource': 0,
  'has_unread': false,
};

/// A Post on the Field itself.
Map<String, Object?> fieldPost(
  String id,
  String excerpt, {
  Profile author = alex,
}) => {
  '__typename': 'v2_ConstellationPost',
  'id': id,
  'authorId': author.id,
  'lastActivityAt': '2026-12-19T10:00:00.000Z',
  'expiresAt': null,
  'status': 0,
  'rootExcerpt': excerpt,
  'isPinned': false,
  'hiddenReachCount': 0,
  'has_unread': false,
};
