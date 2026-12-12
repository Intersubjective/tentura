@Tags(['pg'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_read_output_fixture.dart';
import 'mcp_transport_fixture.dart';

final _requestId = generateId('B');
const _questionsId = 'Qmcpquestions';
const _messageText = 'Can we meet at nine?';
const _discussionText = 'The van is booked.';
const _requestTitle = 'Moving day';
const _requestDescription = 'Help moving a desk';
const _offerText = 'I can bring the van';
const _noteText = 'Ask about parking';
const _authorName = 'Anna K.';
const _helperName = 'Sam R.';
final _authorId = generateId('U');
final _helperId = generateId('U');
final _forwardedId = generateId('U');
final _strangerId = generateId('U');
final _viewers = {
  'author': (id: _authorId, canRead: true),
  'helper': (id: _helperId, canRead: true),
  'forwarded viewer': (id: _forwardedId, canRead: true),
  'stranger': (id: _strangerId, canRead: false),
};

Future<void> main() => McpPgFixture.register('read_parity', (fixture) {
  setUpAll(() => _seed(fixture().oauth));

  test(
    'matches GraphQL Request, discussion and private reads for all viewer roles',
    () async {
      final results = <String, (Map<String, Object?>, Map<String, Object?>)>{};
      for (final MapEntry(key: role, value: viewer) in _viewers.entries) {
        final oauth = fixture().oauth;
        final gql = await _readGraphql(oauth, viewer.id);
        _expectFixtureProjection(gql, role, viewer.id, viewer.canRead);
        results[role] = (await _readTool(oauth, viewer.id), gql);
      }

      expect(
        [
          for (final MapEntry(key: role, value: (tool, gql)) in results.entries)
            ..._parityDifferences(role, tool, gql),
        ],
        isEmpty,
      );
    },
  );

  test(
    'identifies the viewer role and field when a fixture leaks a preview',
    () async {
      final oauth = fixture().oauth;
      final gql = await _readGraphql(oauth, _strangerId);
      _expectFixtureProjection(gql, 'stranger', _strangerId, false);
      final matching = await _readTool(oauth, _strangerId);
      final leaking = await _readTool(oauth, _strangerId, leakPreview: true);

      expect(_parityDifferences('stranger', matching, gql), isEmpty);
      expect(_parityDifferences('stranger', leaking, gql), [
        'stranger: discussionPreview',
      ]);

      final authorGraphql = await _readGraphql(oauth, _authorId);
      final authorTool = await _readTool(oauth, _authorId);
      expect(
        _parityDifferences('author', authorTool, authorGraphql),
        isEmpty,
        reason: 'The matching read summary must compare equal after unwrapping',
      );
    },
  );
});

Future<void> _seed(OAuthAuthorizeFixture oauth) async {
  for (final (index, viewer) in _viewers.values.indexed) {
    await oauth.query(
      'INSERT INTO public."user" (id, display_name, public_key) '
      'VALUES (@id, @name, @key)',
      {
        'id': viewer.id,
        'name': switch (viewer.id) {
          final id when id == _authorId => _authorName,
          final id when id == _helperId => _helperName,
          final id => id,
        },
        'key': pgTestPublicKey('mcp-read-parity', index + 1),
      },
    );
  }
  await oauth.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
VALUES (@id, @author, @title, @description, 0, false, now())
''',
    {
      'id': _requestId,
      'author': _authorId,
      'title': _requestTitle,
      'description': _requestDescription,
    },
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@id, @helper, 2, 0, 3)
''',
    {'id': _requestId, 'helper': _helperId},
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @forwarded)
''',
    {'id': _requestId, 'author': _authorId, 'forwarded': _forwardedId},
  );
  await oauth.query(
    '''
INSERT INTO public.coordination_item
  (id, beacon_id, kind, status, title, body, creator_id, published,
   published_at, source, ordering)
VALUES (@scope, @id, 7, 0, 'Questions', '', @author, true, now(), 0, 0)
''',
    {'scope': _questionsId, 'id': _requestId, 'author': _authorId},
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_room_message (beacon_id, author_id, body, thread_item_id)
VALUES (@id, @author, @question, @scope), (@id, @author, @discussion, NULL)
''',
    {
      'id': _requestId,
      'author': _authorId,
      'question': _messageText,
      'discussion': _discussionText,
      'scope': _questionsId,
    },
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, message, status)
VALUES (@id, @helper, @message, 0)
''',
    {'id': _requestId, 'helper': _helperId, 'message': _offerText},
  );
  await oauth.writer.executeWithOwnerScopes(
    [_authorId],
    Sql.named('''
INSERT INTO public.person_note (owner_id, subject_user_id, body)
VALUES (@author, @helper, @body)
'''),
    parameters: {'author': _authorId, 'helper': _helperId, 'body': _noteText},
  );
}

void _expectFixtureProjection(
  Map<String, Object?> gql,
  String role,
  String viewerId,
  bool canReadQuestions,
) {
  final isAuthor = viewerId == _authorId;
  final inDiscussion = isAuthor || viewerId == _helperId;
  expect(
    gql['request'],
    canReadQuestions
        ? {
            'beaconId': _requestId,
            'title': _requestTitle,
            'description': _requestDescription,
            'owner': {'id': _authorId, 'displayName': _authorName},
          }
        : isNull,
    reason: 'Request summary for $role',
  );
  expect(gql['canReadQuestions'], canReadQuestions, reason: role);
  expect(
    gql['questions'],
    canReadQuestions ? [containsPair('body', _messageText)] : isEmpty,
    reason: 'Questions for $role',
  );
  expect(
    gql['discussion'],
    inDiscussion ? [containsPair('body', _discussionText)] : isEmpty,
    reason: 'Discussion for $role',
  );
  if (inDiscussion) {
    expect(
      gql['discussionPreview'],
      containsPair('excerpt', _discussionText),
      reason: 'Discussion preview for $role',
    );
  } else {
    expect(gql, isNot(contains('discussionPreview')), reason: role);
  }
  expect(
    gql['offers'],
    isAuthor
        ? [
            {
              'message': _offerText,
              'user': {'id': _helperId, 'displayName': _helperName},
            },
          ]
        : isEmpty,
    reason: 'Offers in the author view for $role',
  );
  expect(
    gql['notes'],
    isAuthor
        ? [
            {'body': _noteText},
          ]
        : isEmpty,
    reason: 'Private notes for $role',
  );
}

Future<Map<String, Object?>> _readGraphql(
  OAuthAuthorizeFixture oauth,
  String userId,
) async {
  final token = getIt<AuthCase>().issueAccessToken(userId).rawToken;
  Future<Map<String, Object?>> query(String document) async {
    final response = await oauth.api(
      Request(
        'POST',
        Uri.parse(oauth.origin).resolve('/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'query': document,
          'variables': {
            'id': _requestId,
            'scope': _questionsId,
            'subject': _helperId,
            'authorView': userId == _authorId,
          },
        }),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    final decoded = jsonDecode(body) as Map<String, Object?>;
    expect(decoded, isNot(contains('errors')), reason: body);
    return decoded['data']! as Map<String, Object?>;
  }

  final summary = await query(r'''
query ReadSummary($id: String!, $subject: String!, $authorView: Boolean!) {
  request: beaconChildPreview(beaconId: $id) {
    beaconId title description owner { id displayName }
  }
  access: BeaconLobbyAccess(beaconId: $id) { canRead }
  offers: helpOffersWithCoordination(id: $id) @include(if: $authorView) {
    message user { id displayName }
  }
  notes: personNote(subjectUserId: $subject) { body }
}
''');
  final readQuestions =
      (summary['access']! as Map<String, Object?>)['canRead']! as bool;
  final discussion = userId == _authorId || userId == _helperId
      ? await query(r'''
query Discussion($id: String!) {
  messages: RoomMessageList(beaconId: $id) { id body authorId authorTitle }
  threads: beaconThreads(beaconId: $id) {
    threadKind
    lastMessagePreview { excerpt hasAttachment }
  }
}
''')
      : null;
  final general = discussion == null
      ? null
      : _rows(discussion['threads']).singleWhere(
          (thread) => thread['threadKind'] == 'general',
        );
  return {
    'request': summary['request'],
    'canReadQuestions': readQuestions,
    'questions': readQuestions
        ? (await query(r'''
query Questions($id: String!, $scope: String!) {
  messages: RoomMessageList(beaconId: $id, threadItemId: $scope) {
    id body authorId authorTitle
  }
}
'''))['messages']
        : <Object?>[],
    'discussion': discussion?['messages'] ?? <Object?>[],
    if (general != null) 'discussionPreview': general['lastMessagePreview'],
    'offers': summary['offers'] ?? <Object?>[],
    'notes': summary['notes'],
  };
}

Iterable<Map<String, Object?>> _rows(Object? value) =>
    (value! as List<Object?>).cast<Map<String, Object?>>();

Future<Map<String, Object?>> _readTool(
  OAuthAuthorizeFixture oauth,
  String userId, {
  bool leakPreview = false,
}) async {
  final session = await oauth.session(user: userId);
  final code = await oauth.approveCode(
    browserSession: session,
    scopes: ['tentura.read', 'discussions.read'],
  );
  final token = (await expectIssuedTokens(await oauth.redeem(code))).access;

  const name = 'tentura_test_read_summary';
  var invocations = 0;
  final tool = (
    title: 'Read Request and people summary',
    requiredScopes: const ['tentura.read', 'discussions.read'],
    readOnlyHint: true,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const <String, Object?>{'type': 'object'},
    outputSchema: const <String, Object?>{'type': 'object'},
    invoke: (Map<String, Object?> _) async {
      invocations++;
      final backing = await _readGraphql(oauth, userId);
      return _toolSummary(backing, leakPreview: leakPreview);
    },
  );
  final probe = createMcpProbe(
    oauth.api,
    Uri.parse(oauth.origin),
    requestContext: {
      ...mcpRegistryContext(),
      'tentura.test.mcpTools': <String, McpTool>{name: tool},
    },
  );
  final response = await probe.post(
    'tools/call',
    token: token,
    revision: '2025-11-25',
    params: {'name': name},
  );
  final result = requireResult(response);
  expect(invocations, 1);
  return result['structuredContent']! as Map<String, Object?>;
}

// Assemble the fixture tool's source fields from the same resolver projection
// as its GraphQL equivalent. The production MCP call encodes the result.
Map<String, Object?> _toolSummary(
  Map<String, Object?> backing, {
  required bool leakPreview,
}) {
  final request = backing['request'] as Map<String, Object?>?;
  final owner = request?['owner'] as Map<String, Object?>?;
  final preview = backing['discussionPreview'] as Map<String, Object?>?;
  return {
    ...backing,
    if (request != null && owner != null)
      'request': {
        ...request,
        'title': authoredText(request['title']! as String, authorId: _authorId),
        'description': authoredText(
          request['description']! as String,
          authorId: _authorId,
        ),
        'owner': _person(owner),
      },
    for (final section in ['questions', 'discussion'])
      section: [
        for (final message in _rows(backing[section]))
          {
            ...message,
            'body': authoredText(
              message['body']! as String,
              authorId: message['authorId']! as String,
              author: message['authorTitle']! as String,
            ),
            'authorTitle': authoredText(
              message['authorTitle']! as String,
              authorId: message['authorId']! as String,
            ),
          },
      ],
    if (preview != null)
      'discussionPreview': {
        ...preview,
        'excerpt': authoredText(
          preview['excerpt']! as String,
          authorId: _authorId,
        ),
      },
    'offers': [
      for (final offer in _rows(backing['offers']))
        {
          'message': authoredText(
            offer['message']! as String,
            authorId: _helperId,
            author: _helperName,
          ),
          'user': _person(offer['user']! as Map<String, Object?>),
        },
    ],
    'notes': [
      for (final note in _rows(backing['notes']))
        {'body': authoredText(note['body']! as String, authorId: _authorId)},
    ],
    if (leakPreview)
      'discussionPreview': {
        'excerpt': authoredText(_discussionText, authorId: _authorId),
        'hasAttachment': false,
      },
  };
}

Map<String, Object?> _person(Map<String, Object?> person) => {
  ...person,
  'displayName': authoredText(
    person['displayName']! as String,
    authorId: person['id']! as String,
    author: person['displayName']! as String,
  ),
};

List<String> _parityDifferences(
  String role,
  Map<String, Object?> tool,
  Map<String, Object?> gql,
) => [
  for (final field in {...tool.keys, ...gql.keys})
    if (tool.containsKey(field) != gql.containsKey(field) ||
        !equals(gql[field]).matches(_unwrap(tool[field]), {}))
      '$role: $field',
];

Object? _unwrap(Object? value) => switch (value) {
  {'untrusted': true, 'text': final String text} => text,
  final Map<String, Object?> fields => fields.map(
    (key, value) => MapEntry(key, _unwrap(value)),
  ),
  final List<Object?> items => items.map(_unwrap).toList(),
  _ => value,
};
