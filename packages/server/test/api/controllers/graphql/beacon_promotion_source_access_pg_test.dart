@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';

import '../../../agent/grants/agent_grants_pg_fixture.dart';
import '../../../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../../../agent/requests/mcp_child_fixture.dart';

const _messageText = 'Someone should take the piano separately';
const _foreignText = 'The spare key is under the mat';

String _promotionSourceSelection(String parent, String message) => '''
beaconPromotionSource(parentBeaconId: "$parent", sourceMessageId: "$message") {
  sourceBeaconId
  sourceMessageId
  textPreview
  author { id displayName }
}
''';

Future<String> _postMessage(
  Lifecycle f,
  String requestId,
  String authorId,
  String body,
) async =>
    (await getIt<BeaconRoomCase>().createMessage(
      beaconId: requestId,
      userId: authorId,
      body: body,
    ))['id']!
        as String;

Future<Map<String, Object?>> _postPromotionSource(
  Lifecycle f, {
  required String parent,
  required String message,
  String? jwt,
}) async {
  final document = '{ ${_promotionSourceSelection(parent, message)} }';
  final uri = f.api.probe.baseUrl.resolve('/api/v2/graphql');
  final headers = <String, String>{'content-type': 'application/json'};
  if (jwt != null) {
    headers['authorization'] = 'Bearer $jwt';
  }
  final response = await f.api.oauth.api(
    Request(
      'POST',
      uri,
      headers: headers,
      body: jsonEncode({'query': document}),
    ),
  );
  final raw = await response.readAsString();
  if (response.statusCode == 401) {
    return {'httpStatus': 401, 'body': raw};
  }
  expect(response.statusCode, 200, reason: raw);
  return jsonDecode(raw) as Map<String, Object?>;
}

void _expectNoPromotionPayload(
  Map<String, Object?> body, {
  required Iterable<String> secrets,
}) {
  if (body['httpStatus'] == 401) {
    final raw = body['body']! as String;
    for (final secret in secrets) {
      expect(raw, isNot(contains(secret)));
    }
    return;
  }
  final data = body['data'] as Map<String, Object?>?;
  expect(data?['beaconPromotionSource'], isNull);
  expect(body['errors'], isNotNull);
  final encoded = jsonEncode(body);
  for (final secret in secrets) {
    expect(encoded, isNot(contains(secret)), reason: 'response leaked $secret');
  }
}

Future<void> main() => lifecycleTests('beacon_promotion_source_access', (
  fixture,
) {
  test(
    'the author and an admitted participant read the promotion source text and author',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final admitted = await admitWriter(f, parent);
      final message = await _postMessage(
        f,
        parent,
        f.author.id,
        _messageText,
      );

      for (final viewer in [f.author, admitted]) {
        final row =
            (await f.api.graphqlSuccess(
                  viewer.jwt,
                  '{ ${_promotionSourceSelection(parent, message)} }',
                  'beaconPromotionSource',
                ))!
                as Map<String, Object?>;
        expect(row['textPreview'], _messageText);
        expect(row['sourceMessageId'], message);
        expect(row['sourceBeaconId'], parent);
        final author = row['author']! as Map<String, Object?>;
        expect(author['id'], f.author.id);
        expect(author['displayName'], isNotEmpty);
      }
    },
  );

  test(
    'viewers without admission, removed participants and unauthenticated callers '
    'are refused without the text, author or message id',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final nonAdmittedReader = await f.reader(parent);
      expect(await nonAdmittedReader.canSee(parent), isTrue);

      final helperId = (await f.data.admitCommitters(parent, count: 1)).single;
      final removed = await writer(f.api, helperId, scopes: ['tentura.read']);
      await getIt<CoordinationCase>().removeFromRoom(
        beaconId: parent,
        offerUserId: helperId,
        actorUserId: f.author.id,
        reason: 'Moved away',
      );

      final outsiderId = await PeopleReadPgFixture(
        f.api,
      ).createUser('Outsider');
      final outsider = await writer(f.api, outsiderId, scopes: ['tentura.read']);

      final message = await _postMessage(
        f,
        parent,
        f.author.id,
        _messageText,
      );

      final baseline = await _postPromotionSource(
        f,
        jwt: outsider.jwt,
        parent: parent,
        message: message,
      );
      _expectNoPromotionPayload(
        baseline,
        secrets: [_messageText, message, f.author.id],
      );

      for (final jwt in [
        outsider.jwt,
        nonAdmittedReader.jwt,
        removed.jwt,
      ]) {
        final body = await _postPromotionSource(
          f,
          jwt: jwt,
          parent: parent,
          message: message,
        );
        _expectNoPromotionPayload(
          body,
          secrets: [_messageText, message, f.author.id],
        );
        expect(body['errors'], baseline['errors']);
        expect(body['data'], baseline['data']);
      }

      final withoutCredentials = await _postPromotionSource(
        f,
        parent: parent,
        message: message,
      );
      _expectNoPromotionPayload(
        withoutCredentials,
        secrets: [_messageText, message, f.author.id],
      );
      final missingId = await _postPromotionSource(
        f,
        jwt: outsider.jwt,
        parent: parent,
        message: generateId('R'),
      );
      _expectNoPromotionPayload(
        missingId,
        secrets: [_messageText, message, f.author.id],
      );
      if (withoutCredentials['httpStatus'] == 401) {
        expect(missingId['httpStatus'], 401);
        expect(missingId['body'], withoutCredentials['body']);
      } else {
        expect(missingId['errors'], withoutCredentials['errors']);
        expect(missingId['data'], withoutCredentials['data']);
      }
    },
  );

  test(
    'a Discussion message id from another Request is refused like an unknown id',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final otherRequest = await f.seed();
      final admitted = await admitWriter(f, parent);
      final outsider = await writer(
        f.api,
        await PeopleReadPgFixture(f.api).createUser('Outsider'),
        scopes: ['tentura.read'],
      );
      await _postMessage(f, parent, f.author.id, _messageText);
      final foreignMessage = await _postMessage(
        f,
        otherRequest,
        f.author.id,
        _foreignText,
      );

      final unknownOutsider = await _postPromotionSource(
        f,
        jwt: outsider.jwt,
        parent: parent,
        message: generateId('R'),
      );
      final foreignOutsider = await _postPromotionSource(
        f,
        jwt: outsider.jwt,
        parent: parent,
        message: foreignMessage,
      );

      _expectNoPromotionPayload(
        foreignOutsider,
        secrets: [_messageText, _foreignText, foreignMessage, f.author.id],
      );
      expect(foreignOutsider['errors'], unknownOutsider['errors']);
      expect(foreignOutsider['data'], unknownOutsider['data']);

      for (final jwt in [f.author.jwt, admitted.jwt]) {
        final unknown = await _postPromotionSource(
          f,
          jwt: jwt,
          parent: parent,
          message: generateId('R'),
        );
        final foreign = await _postPromotionSource(
          f,
          jwt: jwt,
          parent: parent,
          message: foreignMessage,
        );

        _expectNoPromotionPayload(
          foreign,
          secrets: [_foreignText, foreignMessage, f.author.id],
        );
        expect(foreign['errors'], unknown['errors']);
        expect(foreign['data'], unknown['data']);
      }
    },
  );
});
