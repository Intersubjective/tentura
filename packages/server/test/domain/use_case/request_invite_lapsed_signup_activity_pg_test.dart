@Tags(['pg', 'mr'])
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

const _author = 'U1c10de0e0001';
const _relay = 'U1c10de0e0002';
const _issuer = 'U1c10de0e0003';
const _request = 'B1c10de0e0001';
const _ancestor = 'F1c10de0e0001';
const _parent = 'F1c10de0e0002';
const _title = 'Community garden';
const _origin = 'http://127.0.0.1:2080';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_REQUEST_INVITE_LAPSED_SIGNUP_ACTIVITY_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_request_invite_lapsed_signup_activity',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late Handler api;
  final devicePublicKey = base64UrlEncode(
    EdDSAPublicKey.fromPEM(Env.kJwtPublicKey.replaceAll(r'\n', '\n')).bytes,
  );

  setUpAll(() async {
    // Activity provenance uses pgmer2; the mr tag serializes its shared service.
    session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    writer = session.writer;
    final db = target.databaseEnv;
    await configureDependencies(
      Env(
        environment: Environment.dev,
        serverUri: Uri.parse(_origin),
        publicOrigin: _origin,
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
        isNeedInvite: true,
        genealogyNodeKeySecret: 'test-genealogy-secret',
      ),
    );
    await getIt.allReady(ignorePendingAsyncCreation: true);
    api = (await getIt.getAsync<RootRouter>()).routeHandler();
  });

  tearDownAll(() async {
    await getIt.reset();
    await tearDownDisposablePgWriter(session: session);
  });

  Future<Result> query(String sql, Map<String, Object?> args) =>
      writer.execute(Sql.named(sql), parameters: args);

  setUp(() async {
    await writer.execute('''
TRUNCATE public.attention_occurrence, public.notification_outbox,
  public.invitation, public.beacon, public."user" CASCADE
''');
    for (final (slot, id) in [_author, _relay, _issuer].indexed) {
      await query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @name, @key)',
        {
          'id': id,
          'name': id == _issuer ? 'Irina Volkova' : 'Garden volunteer',
          'key': pgTestPublicKey('requestInviteLapsedSignupActivity', slot + 1),
        },
      );
    }
  });

  /// Issues a Request invite, makes the Request [lapsed], and signs a new
  /// account up through the invite. Returns the new account id.
  Future<String> signUpThroughInviteToLapsedRequest(
    BeaconStatus lapsed,
  ) async {
    await query(
      '''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at)
VALUES (@request, @author, @title, 'Help planting seedlings', @status, @kind,
  @policy, false, now())
''',
      {
        'request': _request,
        'author': _author,
        'title': _title,
        'status': BeaconStatus.open.smallintValue,
        'kind': BeaconKind.request.value,
        'policy': BeaconForwardPolicyValue.open.value,
      },
    );
    await query(
      '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@ancestor, @request, @author, @relay, NULL),
       (@parent, @request, @relay, @issuer, @ancestor)
''',
      {
        'ancestor': _ancestor,
        'parent': _parent,
        'request': _request,
        'author': _author,
        'relay': _relay,
        'issuer': _issuer,
      },
    );
    final invite = await getIt<InvitationCase>().create(
      userId: _issuer,
      addresseeName: 'New member',
      beaconId: _request,
    );
    await query(
      'UPDATE public.beacon SET status = @status WHERE id = @request',
      {'status': lapsed.smallintValue, 'request': _request},
    );
    expect(
      await query('SELECT status FROM public.beacon WHERE id = @request', {
        'request': _request,
      }),
      [
        [lapsed.smallintValue],
      ],
      reason: 'The Request row stays and carries the lapsed status',
    );
    final authRequest =
        JWT({
          AuthRequestIntent.keyPublicKey: devicePublicKey,
        }).sign(
          EdDSAPrivateKey.fromPEM(Env.kJwtPrivateKey.replaceAll(r'\n', '\n')),
          algorithm: JWTAlgorithm.EdDSA,
          expiresIn: const Duration(minutes: 5),
        );
    final jwt = await getIt<AuthCase>().signUpWithInvite(
      authRequestToken: authRequest,
      invitationId: invite.id,
      displayName: 'New member',
    );
    return getIt<AuthCase>().parseAndVerifyJwt(token: jwt.rawToken).sub;
  }

  /// What the joiner's Activity tab lists, as the app queries it.
  Future<List<Map<String, dynamic>>> activityEvents(String account) async {
    final response = await api(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'authorization':
              'Bearer ${getIt<AuthCase>().issueAccessToken(account).rawToken}',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'query': '''
query {
  attentionFeed(view: "all", surface: "activity") {
    page { items {
      id title body actorUserId presentationKey presentationPayloadJson
      eventsPreview { id title body actorUserId presentationKey
        presentationPayloadJson }
    } }
  }
}
''',
        }),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    final payload = jsonDecode(body) as Map<String, dynamic>;
    expect(payload['errors'], anyOf(isNull, isEmpty), reason: body);
    final page =
        ((payload['data'] as Map)['attentionFeed'] as Map)['page'] as Map;
    return [
      for (final item in (page['items'] as List).cast<Map<String, dynamic>>())
        for (final event in [
          item,
          ...(item['eventsPreview'] as List).cast<Map<String, dynamic>>(),
        ])
          event,
    ];

  }

  for (final (lapsed, label) in [
    (BeaconStatus.closed, 'a closed Request'),
    (BeaconStatus.deleted, 'a deleted Request'),
  ]) {
    group('New account joins through an invite to $label', () {
      test(
        'Activity lists one row from the inviter that carries the closed '
        'Request title for the card copy',
        () async {
          final joiner = await signUpThroughInviteToLapsedRequest(lapsed);

          final rows = (await activityEvents(joiner))
              .where(
                (event) =>
                    '${event['title']} ${event['body']} '
                            '${event['presentationPayloadJson']}'
                        .contains(_title),
              )
              .toList();

          expect(
            rows,
            hasLength(1),
            reason: 'The joiner must be told the Request closed, once',
          );
          final row = rows.single;
          expect(row['actorUserId'], _issuer);
          expect(row['presentationKey'], 'mutual_connection_formed');
          expect(
            jsonDecode(row['presentationPayloadJson'] as String),
            containsPair('lapsedRequestTitle', _title),
            reason: 'The app renders «<title> has already closed» from this '
                'field; without it the card only says "connected"',
          );
        },
      );

      test('consumes the invite for the new account', () async {
        final joiner = await signUpThroughInviteToLapsedRequest(lapsed);

        expect(
          await query('SELECT invited_id FROM public.invitation', {}),
          [
            [joiner],
          ],
        );
      });

      test('the joiner is connected but never forwarded the Request', () async {
        final joiner = await signUpThroughInviteToLapsedRequest(lapsed);

        expect(
          await query(
            'SELECT subject, object FROM public.vote_user '
            'WHERE (subject = @issuer AND object = @joiner) '
            'OR (subject = @joiner AND object = @issuer)',
            {'issuer': _issuer, 'joiner': joiner},
          ),
          hasLength(2),
        );
        expect(
          await query(
            'SELECT 1 FROM public.beacon_forward_edge '
            'WHERE recipient_id = @joiner',
            {'joiner': joiner},
          ),
          isEmpty,
        );
      });
    });
  }
}
