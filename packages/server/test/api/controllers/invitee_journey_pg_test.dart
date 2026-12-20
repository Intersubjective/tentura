@Tags(['pg'])
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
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
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';

const _origin = 'http://127.0.0.1:2080';
const _inviter = 'U1b13a0000001';
const _member = 'U1b13a0000002';
const _inviterName = 'Rowan Organiser';
const _memberName = 'Existing Member';
const _applicant = 'U1b13a0000003';
const _applicantName = 'Earlier Applicant';
const _newName = 'Newcomer Sam';
const _title = 'Repaint the community hall';
const _description = 'Bring rollers on Sunday.';
const _privateNote = 'owes me money, keep it quiet';
const _privateTag = 'Unreliable neighbour';

/// The invitee's side of an invite link, end to end over the real router and
/// PostgreSQL: what the landing preview shows, what signup and a signed-in
/// accept do, and what they must never do (reveal the inviter's private
/// notes, admit to a Request, or survive expiry or deletion).
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_INVITEE_JOURNEY_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_invitee_journey',
  );

  late Connection writer;
  late Handler api;
  late Env env;
  late InvitationCase invitations;

  group('Invitee journey through invite links', () {
    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      final db = target.databaseEnv;
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      env = Env(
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
      );
      await configureSessionDatabaseTestGraph(env);
      api = (await getIt.getAsync<RootRouter>()).routeHandler();
      invitations = getIt<InvitationCase>();
    });

    setUp(() async {
      await writer.execute('''
TRUNCATE public.invitation, public.beacon, public.phantom, public."user" CASCADE
''');
      for (final (index, (id, name)) in [
        (_inviter, _inviterName),
        (_member, _memberName),
        (_applicant, _applicantName),
      ].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
          parameters: {
            'id': id,
            'name': name,
            'key': pgTestPublicKey('inviteeJourney', index + 1),
          },
        );
      }
    });

    String bearer(String user) =>
        getIt<AuthCase>().issueAccessToken(user).rawToken;

    Future<({int status, String body})> send(
      String method,
      String path, {
      String? token,
      Map<String, Object?>? json,
    }) async {
      final response = await api(
        Request(
          method,
          Uri.parse('$_origin$path'),
          headers: {
            'authorization': ?(token == null ? null : 'Bearer $token'),
            if (json != null) 'content-type': 'application/json',
          },
          body: json == null ? null : jsonEncode(json),
        ),
      );
      return (status: response.statusCode, body: await response.readAsString());
    }

    /// Landing (anonymous GET) or the app (bearer POST) preview, as raw text
    /// so privacy checks see every byte the invitee receives.
    Future<String> previewText(String link, {String? as}) async {
      final response = await send(
        as == null ? 'GET' : 'POST',
        link.contains('?')
            ? '/api/v2/invite/${link.replaceFirst('?', '/preview?')}'
            : '/api/v2/invite/$link/preview',
        token: as == null ? null : bearer(as),
      );
      expect(response.status, 200, reason: response.body);
      return response.body;
    }

    Future<Map<String, Object?>> preview(String link, {String? as}) async =>
        jsonDecode(await previewText(link, as: as)) as Map<String, Object?>;

    Future<({int status, String body})> acceptAsExisting(
      String code, {
      String? as,
    }) => send(
      'POST',
      '/api/v2/invite/$code/accept-as-existing',
      token: as == null ? null : bearer(as),
    );

    Future<Map<String, Object?>> graphql(
      String user,
      String document, [
      Map<String, Object?> variables = const {},
    ]) async {
      final response = await send(
        'POST',
        '/api/v2/graphql',
        token: bearer(user),
        json: {'query': document, 'variables': variables},
      );
      expect(response.status, 200, reason: response.body);
      return jsonDecode(response.body) as Map<String, Object?>;
    }

    Future<Object?> graphqlData(
      String user,
      String document,
      String field, [
      Map<String, Object?> variables = const {},
    ]) async {
      final body = await graphql(user, document, variables);
      expect(body['errors'], isNull, reason: '$field: ${jsonEncode(body)}');
      return (body['data']! as Map<String, Object?>)[field];
    }

    Future<String> publishRequest({bool discoverable = false}) async {
      final id = generateId('B');
      await writer.execute(
        Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at)
VALUES (@id, @inviter, @title, @description, @status, @kind, @policy,
  @discoverable, now())
'''),
        parameters: {
          'id': id,
          'inviter': _inviter,
          'title': _title,
          'description': _description,
          'status': BeaconStatus.open.smallintValue,
          'kind': BeaconKind.request.value,
          'policy': BeaconForwardPolicyValue.open.value,
          'discoverable': discoverable,
        },
      );
      return id;
    }

    Future<String> basicCode() async =>
        (await invitations.create(userId: _inviter, addresseeName: 'Guest')).id;

    Future<String> requestCode(String request) async =>
        (await invitations.create(
          userId: _inviter,
          addresseeName: 'Guest',
          beaconId: request,
        )).id;

    Future<String> phantom() async =>
        (await graphqlData(
              _inviter,
              'mutation { phantomCreate(name: "Paint helper") }',
              'phantomCreate',
            ))!
            as String;

    /// The personal Request link the Request share returns:
    /// `/invite/<code>?r=<request>` while the share waits for redemption.
    Future<({String code, String link})> personalRequestLink(
      String request,
      String person,
    ) async {
      final path =
          (await graphqlData(
                _inviter,
                r'''
mutation Share($beacon: String!, $person: String!) {
  beaconForwardToPhantom(beaconId: $beacon, phantomId: $person)
}
''',
                'beaconForwardToPhantom',
                {'beacon': request, 'person': person},
              ))!
              as String;
      final uri = Uri.parse(_origin).resolve(path);
      expect(uri.queryParameters['r'], request, reason: path);
      final code = uri.pathSegments.last;
      return (code: code, link: '$code?r=$request');
    }

    Future<String> signUp(String code) async {
      final publicKey = EdDSAPublicKey.fromPEM(
        Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
      );
      final privateKey = EdDSAPrivateKey.fromPEM(
        Env.kJwtPrivateKey.replaceAll(r'\n', '\n'),
      );
      final token =
          JWT({
            AuthRequestIntent.keyPublicKey: base64UrlEncode(publicKey.bytes),
            AuthRequestIntentSignUp.keyCode: code,
          }).sign(
            privateKey,
            algorithm: JWTAlgorithm.EdDSA,
            expiresIn: const Duration(minutes: 5),
          );
      final response = await send(
        'POST',
        '/api/v2/graphql',
        json: {
          'query': r'''
mutation SignUp($token: String!, $name: String!) {
  signUp(authRequestToken: $token, displayName: $name) { subject }
}
''',
          'variables': {'token': token, 'name': _newName},
        },
      );
      expect(response.status, 200, reason: response.body);
      final body = jsonDecode(response.body) as Map<String, Object?>;
      expect(body['errors'], isNull, reason: response.body);
      final signUp =
          (body['data']! as Map<String, Object?>)['signUp']!
              as Map<String, Object?>;
      return signUp['subject']! as String;
    }

    Future<int> count(String sql, Map<String, Object?> parameters) async =>
        (await writer.execute(
              Sql.named(sql),
              parameters: parameters,
            )).single.single!
            as int;

    Future<int> friendships(String user) => count(
      '''
SELECT count(*)::int FROM public.vote_user
WHERE amount > 0 AND ((subject = @inviter AND object = @user)
  OR (subject = @user AND object = @inviter))
''',
      {'inviter': _inviter, 'user': user},
    );

    Future<int> deliveries(String user) => count(
      'SELECT count(*)::int FROM public.beacon_forward_edge '
      'WHERE recipient_id = @user',
      {'user': user},
    );

    Future<int> commitments(String user) async =>
        await count(
          'SELECT count(*)::int FROM public.beacon_help_offer '
          'WHERE user_id = @user',
          {'user': user},
        ) +
        await count(
          'SELECT count(*)::int FROM public.beacon_participant '
          'WHERE user_id = @user',
          {'user': user},
        );

    Future<int> agentGrants(String user) => count(
      'SELECT count(*)::int FROM public.agent_grant WHERE user_id = @user',
      {'user': user},
    );

    /// Request Chat membership as storage and as the invitee's own reads
    /// show it: the admitted-helper view, the Questions header and the
    /// Inbox room context.
    Future<void> expectOutsideChat(String request, String user) async {
      expect(
        await count(
          'SELECT count(*)::int FROM public.beacon_admitted_helper '
          'WHERE beacon_id = @request AND user_id = @user',
          {'request': request, 'user': user},
        ),
        0,
        reason: '$user is not admitted to the Request Chat',
      );
      final lobby =
          (await graphqlData(
                user,
                'query { BeaconLobby(beaconId: "$request") { isHelper } }',
                'BeaconLobby',
              ))!
              as Map<String, Object?>;
      expect(lobby['isHelper'], isFalse, reason: user);
      final rooms =
          (await graphqlData(
                user,
                r'query R($ids: [String!]) { InboxRoomContextBatch(beaconIds: $ids) { beaconId isRoomMember } }',
                'InboxRoomContextBatch',
                {
                  'ids': [request],
                },
              ))!
              as List<Object?>;
      for (final row in rooms.cast<Map<String, Object?>>()) {
        expect(row['isRoomMember'], isFalse, reason: '$user: $row');
      }
    }

    /// The author's applicant and admission lists, as the author reads them.
    Future<List<String>> authorParticipantList(String request) async => [
      for (final (document, field) in [
        (
          'query { BeaconParticipantList(beaconId: "$request") '
              '{ userId role status } }',
          'BeaconParticipantList',
        ),
        (
          'query { helpOffersWithCoordination(id: "$request") '
              '{ userId status roomAccess } }',
          'helpOffersWithCoordination',
        ),
      ])
        for (final row
            in (await graphqlData(_inviter, document, field))! as List<Object?>)
          '$field ${jsonEncode(row)}',
    ]..sort();

    Future<int?> questionsAccess(String request, String user) async {
      final rows = await writer.execute(
        Sql.named('''
SELECT access FROM public.questions_access_levels(@id, ARRAY[@user]::text[])
'''),
        parameters: {'id': request, 'user': user},
      );
      return rows.isEmpty ? 0 : rows.single.single as int?;
    }

    Future<void> backdate(String code) => writer.execute(
      Sql.named(
        'UPDATE public.invitation SET created_at = @at WHERE id = @code',
      ),
      parameters: {
        'code': code,
        'at': DateTime.now().toUtc().subtract(
          env.invitationTTL + const Duration(days: 1),
        ),
      },
    );

    void expectRequestPurpose(Map<String, Object?> body, String request) {
      expect(
        body['beacon'],
        allOf(
          containsPair('id', request),
          containsPair('kind', 'request'),
          containsPair('title', _title),
          containsPair('description', _description),
          containsPair('lapsed', false),
        ),
        reason: jsonEncode(body),
      );
    }

    void expectNothingShown(Map<String, Object?> body, String status) {
      expect(body['codeStatus'], status, reason: jsonEncode(body));
      expect(body['suggestedAction'], status, reason: jsonEncode(body));
      expect(body['inviter'], isNull, reason: jsonEncode(body));
      expect(body, isNot(contains('beacon')));
      for (final hidden in [_inviterName, _title, _description]) {
        expect(jsonEncode(body), isNot(contains(hidden)));
      }
    }

    group('allowed inviter', () {
      test(
        'an anonymous preview of a basic link names the inviter and no Request',
        () async {
          final code = await basicCode();
          final body = await preview(code);
          expect(body, containsPair('codeStatus', 'available'));
          expect(body, containsPair('callerStatus', 'anonymous'));
          expect(body, containsPair('suggestedAction', 'accept-as-new'));
          expect(
            body['inviter'],
            allOf(
              containsPair('id', _inviter),
              containsPair('displayName', _inviterName),
            ),
          );
          expect(body, isNot(contains('beacon')));
        },
      );

      // Across a block a basic link reads exactly like an unknown code, so
      // the preview names no inviter and does not disclose the block
      // (the policy blocked_placeholder_request_invite_pg_test pins).
      test(
        'a block in either direction hides the inviter from a signed-in preview',
        () async {
          final code = await basicCode();
          final unknown = await previewText(generateId('I'), as: _member);
          final blocks = getIt<UserBlockCase>();
          await blocks.block(
            blockerId: _inviter,
            blockedId: _member,
            cascadeMode: 0,
          );
          expectNothingShown(await preview(code, as: _member), 'invalid');
          expect(await previewText(code, as: _member), unknown);

          await blocks.unblock(blockerId: _inviter, blockedId: _member);
          expect(
            await preview(code, as: _member),
            containsPair('codeStatus', 'available'),
          );
          await blocks.block(
            blockerId: _member,
            blockedId: _inviter,
            cascadeMode: 0,
          );
          expectNothingShown(await preview(code, as: _member), 'invalid');
          expect(await previewText(code, as: _member), unknown);
        },
      );
    });

    group('Request purpose', () {
      test(
        'a Request invitation shows the Request anonymously and signed in',
        () async {
          final request = await publishRequest();
          final code = await requestCode(request);

          final anonymous = await preview(code);
          expect(anonymous, containsPair('suggestedAction', 'accept-as-new'));
          expectRequestPurpose(anonymous, request);

          final signedIn = await preview(code, as: _member);
          expect(signedIn, containsPair('callerStatus', 'existing-user'));
          expect(
            signedIn,
            containsPair('suggestedAction', 'accept-as-existing'),
          );
          expect(
            signedIn['inviter'],
            containsPair('displayName', _inviterName),
          );
          expectRequestPurpose(signedIn, request);
        },
      );

      test(
        'a personal link with a pending Request share shows that Request',
        () async {
          final request = await publishRequest();
          final share = await personalRequestLink(request, await phantom());

          final anonymous = await preview(share.link);
          expect(anonymous, containsPair('codeStatus', 'available'));
          expectRequestPurpose(anonymous, request);

          final signedIn = await preview(share.link, as: _member);
          expect(signedIn, containsPair('callerStatus', 'existing-user'));
          expect(
            signedIn,
            containsPair('suggestedAction', 'accept-as-existing'),
          );
          expectRequestPurpose(signedIn, request);
        },
      );
    });

    group('signup and signed-in acceptance', () {
      test(
        'signing up with a basic link befriends the inviter and consumes it',
        () async {
          final code = await basicCode();
          final joined = await signUp(code);

          expect(await friendships(joined), 2, reason: 'reciprocal friendship');
          final claim = await writer.execute(
            Sql.named(
              'SELECT invited_id, accepted_at FROM public.invitation '
              'WHERE id = @code',
            ),
            parameters: {'code': code},
          );
          expect(claim.single[0], joined);
          expect(claim.single[1], isNotNull);

          final again = await preview(code);
          expect(again, containsPair('codeStatus', 'consumed'));
          expect(again, containsPair('suggestedAction', 'consumed'));
        },
      );

      test(
        'an existing account accepts once; a replay and a missing sign-in are refused',
        () async {
          final code = await basicCode();

          final anonymous = await acceptAsExisting(code);
          expect(anonymous.status, 401, reason: anonymous.body);
          expect(await friendships(_member), 0);

          final accepted = await acceptAsExisting(code, as: _member);
          expect(accepted.status, 200, reason: accepted.body);
          expect(jsonDecode(accepted.body), {
            'ok': true,
            'requestLapsed': false,
          });
          expect(await friendships(_member), 2);

          final replay = await acceptAsExisting(code, as: _member);
          expect(replay.status, 404, reason: replay.body);
          expect(await friendships(_member), 2, reason: 'no second friendship');
        },
      );
    });

    group('links that no longer work', () {
      test(
        'an expired basic link previews as expired and cannot be accepted',
        () async {
          final code = await basicCode();
          await backdate(code);

          final body = await preview(code);
          expect(body, containsPair('codeStatus', 'expired'));
          expect(body, containsPair('suggestedAction', 'expired'));
          final signedIn = await preview(code, as: _member);
          expect(signedIn, containsPair('suggestedAction', 'expired'));

          final accept = await acceptAsExisting(code, as: _member);
          expect(accept.status, 404, reason: accept.body);
          expect(await friendships(_member), 0);
          expect(await deliveries(_member), 0);
        },
      );

      test(
        'an expired Request link shows no Request and delivers nothing on accept',
        () async {
          final request = await publishRequest();
          final code = await requestCode(request);
          await backdate(code);

          for (final body in [
            await preview(code),
            await preview(code, as: _member),
          ]) {
            expect(body, containsPair('codeStatus', 'expired'));
            expect(body, containsPair('suggestedAction', 'expired'));
          }

          final accept = await acceptAsExisting(code, as: _member);
          expect(accept.status, 404, reason: accept.body);
          expect(await friendships(_member), 0);
          expect(await deliveries(_member), 0, reason: 'no Request delivery');
          expect(await commitments(_member), 0);
          // A denial may come back as a GraphQL error or as data that grants
          // no read; either way the expired link opened no Questions access.
          final lobby = await graphql(
            _member,
            'query { BeaconLobbyAccess(beaconId: "$request") { canRead } }',
          );
          final errors = lobby['errors'] as List<Object?>?;
          final access = (lobby['data'] as Map<String, Object?>?)?[
              'BeaconLobbyAccess'];
          expect(
            (errors != null && errors.isNotEmpty) ||
                access == null ||
                (access as Map<String, Object?>)['canRead'] == false,
            isTrue,
            reason:
                'the expired link opened no Questions access: '
                '${jsonEncode(lobby)}',
          );
        },
      );

      test(
        'a Request link the inviter deleted reveals nothing and cannot be accepted',
        () async {
          final request = await publishRequest();
          final code = await requestCode(request);
          expect(
            await graphqlData(
              _inviter,
              'mutation { invitationDelete(id: "$code") }',
              'invitationDelete',
            ),
            isTrue,
          );

          expectNothingShown(await preview(code), 'invalid');
          expectNothingShown(await preview(code, as: _member), 'invalid');

          final accept = await acceptAsExisting(code, as: _member);
          expect(accept.status, 404, reason: accept.body);
          expect(await friendships(_member), 0);
          expect(await deliveries(_member), 0);
          expect(await commitments(_member), 0);
        },
      );
    });

    test(
      "the inviter's private note and tags on the invited person never reach the invitee",
      () async {
        final request = await publishRequest();
        final person = await phantom();
        expect(
          await graphqlData(
            _inviter,
            r'''
mutation Note($person: String!, $body: String!) {
  personNoteUpsert(subjectPhantomId: $person, body: $body)
}
''',
            'personNoteUpsert',
            {'person': person, 'body': _privateNote},
          ),
          isTrue,
        );
        final tag =
            ((await graphqlData(
                      _inviter,
                      r'''
mutation Tag($name: String!, $op: String!) {
  personTagCreate(name: $name, clientOpId: $op) { id }
}
''',
                      'personTagCreate',
                      {'name': _privateTag, 'op': generateId('O')},
                    ))!
                    as Map<String, Object?>)['id']!
                as String;
        expect(
          await graphqlData(
            _inviter,
            r'''
mutation Apply($ops: [PersonTagMemberOpInput!]!, $op: String!) {
  personTagMembersApply(ops: $ops, clientOpId: $op)
}
''',
            'personTagMembersApply',
            {
              'ops': [
                {'tagId': tag, 'personId': person, 'op': 'add', 'source': 0},
              ],
              'op': generateId('O'),
            },
          ),
          isTrue,
        );
        final share = await personalRequestLink(request, person);

        // Reads the invitee can make about the invited person itself, keyed
        // by the phantom id the note and tag are attached to. A denial
        // (GraphQL error) is fine; any echo of the note or tag is not.
        final phantomReads = [
          (
            r'query N($p: String!) { personNote(subjectPhantomId: $p) { body subjectPhantomId phantomName } }',
            {'p': person},
          ),
          (
            r'query T($p: String!) { personTagsOf(personId: $p) { own auto { name } } }',
            {'p': person},
          ),
          (
            r'query S($q: String!) { personNoteSearch(q: $q) { subjectUserId subjectPhantomId } }',
            {'q': 'quiet'},
          ),
          ('query { personTags { id name } }', <String, Object?>{}),
        ];

        final seen = <String>[
          await previewText(share.link),
          await previewText(share.link, as: _member),
          await previewText(share.code),
          for (final (document, variables) in phantomReads)
            jsonEncode(await graphql(_member, document, variables)),
        ];
        final accept = await acceptAsExisting(share.code, as: _member);
        expect(accept.status, 200, reason: accept.body);
        seen.add(accept.body);
        await getIt<PhantomMergeCase>().runDue(
          leaseOwner: 'invitee-journey',
          clock: DateTime.timestamp,
        );

        for (final (document, variables) in [
          // After the merge, the same phantom-subject reads again.
          ...phantomReads,
          (
            r'query N($u: String!) { personNote(subjectUserId: $u) { body } }',
            {'u': _inviter},
          ),
          (
            r'query N($u: String!) { personNote(subjectUserId: $u) { body } }',
            {'u': _member},
          ),
          (
            r'query S($q: String!) { personNoteSearch(q: $q) { subjectUserId subjectPhantomId } }',
            {'q': 'money'},
          ),
          ('query { personTags { id name } }', <String, Object?>{}),
          (
            r'query T($u: String!) { personTagsOf(personId: $u) { own } }',
            {'u': _member},
          ),
          (
            r'query L($b: String!) { BeaconLobby(beaconId: $b) { authorId canPost } }',
            {'b': request},
          ),
          (
            r'query P($b: String!) { BeaconParticipantList(beaconId: $b) { userId userTitle broughtHow } }',
            {'b': request},
          ),
        ]) {
          seen.add(jsonEncode(await graphql(_member, document, variables)));
        }
        for (final text in seen) {
          expect(text, isNot(contains(_privateNote)));
          expect(text, isNot(contains(_privateTag)));
          expect(text, isNot(contains(tag)));
        }

        // The inviter still sees their own note and tag on the person.
        final ownNote = jsonEncode(
          await graphqlData(
            _inviter,
            r'query N($u: String!) { personNote(subjectUserId: $u) { body } }',
            'personNote',
            {'u': _member},
          ),
        );
        expect(ownNote, contains(_privateNote));
        expect(
          jsonEncode(
            await graphqlData(
              _inviter,
              'query { personTags { id name } }',
              'personTags',
            ),
          ),
          contains(_privateTag),
        );
      },
    );

    group('no automatic admission', () {
      test(
        'accepting a Request link by signup or as an existing account admits nobody',
        () async {
          final request = await publishRequest(discoverable: true);
          // An earlier applicant reached the Request through its link and
          // offered help through the existing flow, so the author's list is
          // not empty and a change to it is visible.
          final reached = await acceptAsExisting(
            await requestCode(request),
            as: _applicant,
          );
          expect(reached.status, 200, reason: reached.body);
          expect(
            await graphqlData(
              _applicant,
              'mutation { beaconOfferHelp(id: "$request", message: "I can") }',
              'beaconOfferHelp',
            ),
            isTrue,
          );
          final before = await authorParticipantList(request);
          expect(before, isNotEmpty);
          expect(before.join(), contains(_applicant));

          final joined = await signUp(await requestCode(request));
          final accept = await acceptAsExisting(
            await requestCode(request),
            as: _member,
          );
          expect(accept.status, 200, reason: accept.body);
          expect(jsonDecode(accept.body), {
            'ok': true,
            'requestLapsed': false,
          });

          for (final invitee in [joined, _member]) {
            expect(await deliveries(invitee), greaterThan(0), reason: invitee);
            expect(await commitments(invitee), 0, reason: invitee);
            await expectOutsideChat(request, invitee);
            expect(
              await agentGrants(invitee),
              0,
              reason: 'the invitee joined without any assistant',
            );
          }
          expect(await authorParticipantList(request), before);
        },
      );
    });

    group('Questions before commitment', () {
      Future<String> acceptedRequest() async {
        final request = await publishRequest();
        final accept = await acceptAsExisting(
          await requestCode(request),
          as: _member,
        );
        expect(accept.status, 200, reason: accept.body);
        return request;
      }

      /// Posts a Question the way the app does: open the Questions scope,
      /// then send into it. A refused open is a refused post.
      Future<Map<String, Object?>> askQuestion(String request) async {
        final opened = await graphql(
          _member,
          'query { BeaconLobby(beaconId: "$request") { lobbyId canPost } }',
        );
        if (opened['errors'] != null) return opened;
        final lobby =
            (opened['data']! as Map<String, Object?>)['BeaconLobby']!
                as Map<String, Object?>;
        return graphql(
          _member,
          r'''
mutation Ask($b: String!, $t: String!) {
  RoomMessageCreate(beaconId: $b, threadItemId: $t, body: "Which colour?") { id }
}
''',
          {'b': request, 't': lobby['lobbyId']},
        );
      }

      test(
        'an invitee may ask Questions on an open Request without offering help',
        () async {
          final request = await acceptedRequest();
          expect(await questionsAccess(request, _member), 2);
          final asked = await askQuestion(request);
          expect(asked['errors'], isNull, reason: jsonEncode(asked));
          expect(await commitments(_member), 0);
        },
      );

      test(
        'once the Request closes the invitee only reads Questions',
        () async {
          final request = await acceptedRequest();
          await writer.execute(
            Sql.named('UPDATE public.beacon SET status = @s WHERE id = @id'),
            parameters: {'id': request, 's': BeaconStatus.closed.smallintValue},
          );
          expect(await questionsAccess(request, _member), 1);
          final asked = await askQuestion(request);
          expect(asked['errors'], isNotNull, reason: jsonEncode(asked));
        },
      );

      test('a blocked invitee has no Questions access', () async {
        final request = await acceptedRequest();
        await getIt<UserBlockCase>().block(
          blockerId: _inviter,
          blockedId: _member,
          cascadeMode: 0,
        );
        expect(await questionsAccess(request, _member), 0);
        final asked = await askQuestion(request);
        expect(asked['errors'], isNotNull, reason: jsonEncode(asked));
        expect(
          await count(
            'SELECT count(*)::int FROM public.beacon_room_message '
            'WHERE beacon_id = @request AND author_id = @user',
            {'request': request, 'user': _member},
          ),
          0,
        );
      });
    });
  }, skip: await pgSkipReason(target));
}
