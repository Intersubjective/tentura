@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';
import '../../support/post_pending_forward_pg_fixture.dart';

const _origin = 'http://127.0.0.1:2080';
const _sender = 'U806d29daebbd';
const _otherUser = 'U000000000002';
const _inviterName = 'Morgan';
const _title = 'Help with the garden';
const _description = 'We need an extra pair of hands on Saturday.';
const _postBody = 'The garden is open on Sunday.';
const _qaToken = 'forwarded-invite-mail-test';
// The PostgreSQL CI image has no Node.js. The Node-enabled baseline also
// opens each signed-out link through the landing page's real HTTP fetch.
final _checkLanding =
    Platform.environment['TENTURA_TEST_INVITE_LANDING'] == '1';
final _checkRendering =
    Platform.environment['TENTURA_TEST_INVITE_RENDERING'] == '1';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FORWARDED_REQUEST_INVITE_PREVIEW_TEST_DB',
    defaultNamePrefix: 'tentura_test_forwarded_invite_preview',
  );
  final skip = await pgSkipReason(target);

  group('Request excerpts in invites for people not on Tentura yet', () {
    late _Fixtures fixtures;
    late Handler handler;
    late String person;
    late String code;
    late String requestId;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      fixtures = _Fixtures(session.writer);
      final mail = await Directory.systemTemp.createTemp('invite-return-mail-');
      addTearDown(() => mail.delete(recursive: true));
      final db = target.databaseEnv;
      getIt.registerSingleton<OidcProviderPort>(const _FakeGoogleProvider());
      await configureSessionDatabaseTestGraph(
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
          maxConnectionCount: 1,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
          isNeedInvite: true,
          qaSimpleLoginMode: true,
          qaAuthEnabled: true,
          qaAuthToken: _qaToken,
          qaEmailDomains: const ['example.test'],
          emailDebugSinkDir: mail.path,
          oauthPreloadEnabled: false,
        ),
      );
      handler = (await getIt.getAsync<RootRouter>()).routeHandler();
    });

    setUp(() async {
      await fixtures.reset();
      person = await fixtures.person('Avery');
      code = await fixtures.invite(person: person);
      requestId = await fixtures.beacon();
    });

    Future<Map<String, Object?>> preview({
      String? inviteCode,
      String? requestContext,
      String? cookie,
    }) async {
      final url = Uri.parse(
        '$_origin/api/v2/invite/${inviteCode ?? code}/preview',
      );
      final response = await handler(
        Request(
          'GET',
          requestContext == null
              ? url
              : url.replace(queryParameters: {'r': requestContext}),
          headers: {if (cookie != null) 'cookie': cookie},
        ),
      );
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      return jsonDecode(body) as Map<String, Object?>;
    }

    Future<void> closeRequest() async {
      await getIt<ClosureCase>().close(
        authorId: _sender,
        beaconId: requestId,
      );
      final request = await getIt<BeaconRepositoryPort>().getBeaconById(
        beaconId: requestId,
      );
      expect(request.status, BeaconStatus.closed);
    }

    Future<String> existingUserCookie() async {
      final sessions = getIt<SessionCase>();
      final token = await sessions.createSession(accountId: _otherUser);
      return '${sessions.sessionCookieName()}=$token';
    }

    void expectOpenOrAbsent(Map<String, Object?> result) {
      expect(result['beacon'], anyOf(isNull, containsPair('lapsed', false)));
    }

    Future<void> expectClosedPreview(
      Map<String, Object?> result, {
      String? signedOutCode,
      String? callerStatus,
      String? codeStatus,
    }) async {
      final previewMatcher = allOf([
        if (callerStatus != null) containsPair('callerStatus', callerStatus),
        if (codeStatus != null) containsPair('codeStatus', codeStatus),
        containsPair(
          'inviter',
          isA<Map<String, Object?>>().having(
            (inviter) => inviter['id'],
            'id',
            _sender,
          ),
        ),
        containsPair(
          'beacon',
          allOf(
            containsPair('id', requestId),
            containsPair('kind', 'request'),
            containsPair('title', _title),
            containsPair('lapsed', true),
          ),
        ),
      ]);
      if (!_checkLanding || signedOutCode == null) {
        expect(result, previewMatcher);
        return;
      }

      final server = await shelf_io.serve(
        handler,
        InternetAddress.loopbackIPv4,
        0,
      );
      try {
        final link = Uri(
          scheme: 'http',
          host: server.address.address,
          port: server.port,
          path: '/invite/$signedOutCode',
          queryParameters: {'r': requestId},
        );
        final landing = await Process.run(
          'timeout',
          [
            '10s',
            'node',
            '--test',
            '../landing/test/closed_request_invite_links_test.mjs',
          ],
          environment: {'TENTURA_CLOSED_REQUEST_INVITE_URL': link.toString()},
        );
        expect(
          {'preview': result, 'landingExitCode': landing.exitCode},
          allOf(
            containsPair('preview', previewMatcher),
            containsPair('landingExitCode', 0),
          ),
          reason: '${landing.stdout}${landing.stderr}',
        );
      } finally {
        await server.close(force: true);
      }
    }

    for (final signedIn in [false, true]) {
      test(
        'closed Request preview after manual delivery for '
        '${signedIn ? 'the signed-in recipient' : 'a signed-out visitor'}',
        () async {
          final forward = await fixtures.forward(person, requestId);
          final cookie = signedIn ? await existingUserCookie() : null;
          final pending = await preview(
            requestContext: requestId,
            cookie: cookie,
          );
          expectOpenOrAbsent(pending);
          expect(
            pending,
            containsPair(
              'callerStatus',
              signedIn ? 'existing-user' : 'anonymous',
            ),
          );
          await fixtures.connectSenderAndRecipient();
          final merge = await getIt<PhantomMergeCase>().merge(
            ownerId: _sender,
            phantomId: person,
            userId: _otherUser,
            origin: PhantomMergeOrigin.manualLink.code,
          );
          expect(merge, isA<PhantomMerged>());
          // A manual link offers the forward. The sender confirms delivery.
          final delivery = await getIt<PhantomForwardDeliveryCase>()
              .confirmForward(
                senderId: _sender,
                id: forward,
                mergeId: (merge as PhantomMerged).mergeId,
              );
          expect(delivery.deliveredRecipientIds, [_otherUser]);
          await fixtures.expectDelivered(requestId, recipient: _otherUser);
          expectOpenOrAbsent(
            await preview(requestContext: requestId, cookie: cookie),
          );
          await closeRequest();
          await expectClosedPreview(
            await preview(requestContext: requestId, cookie: cookie),
            signedOutCode: signedIn ? null : code,
          );
        },
      );
    }

    group('post-signup invite navigation', () {
      Request signupRequest(String endpoint, String email) => Request(
        'POST',
        Uri.parse('$_origin/api/v2/auth/email/$endpoint'),
        headers: {
          'content-type': 'application/json',
          'referer': '$_origin/invite/$code?r=$requestId',
        },
        body: jsonEncode({'email': email, 'inviteCode': code}),
      );

      Future<({Uri redirect, String cookie})> qaSignup(String email) async {
        final response = await handler(signupRequest('test-login', email));
        final body = await response.readAsString();
        expect(response.statusCode, 200, reason: body);
        final data = jsonDecode(body) as Map<String, Object?>;
        expect(data, containsPair('isNewAccount', true));
        final cookie = response.headers['set-cookie'];
        expect(cookie, isNotNull, reason: 'signup should set a session cookie');
        return (
          redirect: Uri.parse(_origin).resolve(data['redirectUrl']! as String),
          cookie: cookie!.split(';').first,
        );
      }

      void expectInviteReturn(Uri redirect) {
        expect(redirect.origin, _origin);
        expect(redirect.path, '/invite/$code');
        expect(redirect.queryParameters, containsPair('signed_in', '1'));
        expect(redirect.queryParameters, containsPair('new', '1'));
        expect(
          redirect.queryParameters,
          containsPair('r', requestId),
          reason:
              'the return URL should retain the Request from the invite page',
        );
      }

      Future<String> deliverThroughSignup({bool recordForward = true}) async {
        if (recordForward) await fixtures.forward(person, requestId);
        final signup = await qaSignup('qa-closed-link@example.test');
        await getIt<PhantomMergeCase>().runDue(
          leaseOwner: 'invite-preview-test',
          clock: DateTime.timestamp,
        );
        final delivered = await preview(
          requestContext: requestId,
          cookie: signup.cookie,
        );
        expect(delivered, containsPair('codeStatus', 'consumed'));
        expect(delivered, containsPair('callerStatus', 'existing-user'));
        expectOpenOrAbsent(delivered);
        await fixtures.expectDelivered(requestId);
        return signup.cookie;
      }

      // QA diagnosis for GET (anonymous/cookie) and POST (bearer, opened):
      // The Forwards contact copy and plain /invite/:code both omit r.
      // The Request share mutation returns /invite/:code?r=<request>.
      // Landing forwards only r on GET. The app forwards r on GET and on
      // its invalid/blocked POST retry. The server derives opened from POST.
      //
      // Manual link: preview finds the invitation revoked and dispatches to
      // _previewManualDelivery. A plain link takes the missing-ID exit to
      // invalid. A scoped link finds the delivery and returns a closed excerpt.
      // Signup: _previewBeaconForInvite takes the absent-beacon-ID exit for
      // a plain consumed code. With r it finds delivery to the signup account
      // and returns the closed excerpt to that account and anonymous visitors.
      // Undelivered: _previewBeaconForInvite takes the same absent-ID exit
      // for a plain available code. With r it reaches the closed Request
      // branch, but the prior-sender check suppresses the excerpt.
      group('Closed Request on a forwarded invite', () {
        Future<Map<String, Object?>> mutation(
          String query,
          Map<String, String> variables,
        ) async {
          final token = getIt<AuthCase>().issueAccessToken(_sender).rawToken;
          final response = await handler(
            Request(
              'POST',
              Uri.parse('$_origin/api/v2/graphql'),
              headers: {
                'authorization': 'Bearer $token',
                'content-type': 'application/json',
              },
              body: jsonEncode({'query': query, 'variables': variables}),
            ),
          );
          final body = await response.readAsString();
          expect(response.statusCode, 200, reason: body);
          final payload = jsonDecode(body) as Map<String, Object?>;
          expect(payload['errors'], isNull, reason: body);
          return payload['data']! as Map<String, Object?>;
        }

        Future<Uri> shareRequest() async {
          final data = await mutation(
            r'''
mutation Forward($beacon: String!, $person: String!) {
  beaconForwardToPhantom(beaconId: $beacon, phantomId: $person)
}
''',
            {'beacon': requestId, 'person': person},
          );
          return Uri.parse(
            _origin,
          ).resolve(data['beaconForwardToPhantom']! as String);
        }

        Future<String> ensureContactInvite() async {
          final data = await mutation(
            r'''
mutation CopyContactInvite($person: String!) {
  phantomInviteEnsure(id: $person)
}
''',
            {'person': person},
          );
          return data['phantomInviteEnsure']! as String;
        }

        void expectPlainOpen(Map<String, Object?> result, String codeStatus) {
          expect(
            result,
            allOf(
              containsPair('codeStatus', codeStatus),
              isNot(contains('beacon')),
            ),
            reason: 'Opening a plain link while the Request is still open',
          );
        }

        for (final delivery in ['manual link', 'signup', 'undelivered']) {
          final state = delivery == 'undelivered'
              ? 'when the forward is undelivered'
              : 'after delivery through $delivery';
          test('shows the closed Request $state', () async {
            final requestLink = await shareRequest();
            code = await ensureContactInvite();
            expect(requestLink.path, '/invite/$code');
            expect(requestLink.queryParameters, {'r': requestId});
            final plainLink = Uri.parse('$_origin/invite/$code');

            expectPlainOpen(await preview(), 'available');
            final open = await preview(requestContext: requestId);
            expect(open, _requestPreview(requestId));
            expect(open['beacon'], containsPair('lapsed', false));

            var cookie = await existingUserCookie();
            if (delivery == 'signup') {
              cookie = await deliverThroughSignup(recordForward: false);
              expectPlainOpen(await preview(), 'consumed');
              expectPlainOpen(await preview(cookie: cookie), 'consumed');
              final open = await preview(
                requestContext: requestId,
                cookie: cookie,
              );
              expect(open, _requestPreview(requestId));
              expect(open['beacon'], containsPair('lapsed', false));
            } else if (delivery == 'manual link') {
              final forward = await fixtures.pendingForwardId(
                person,
                requestId,
              );
              await fixtures.connectSenderAndRecipient();
              final merge = await getIt<PhantomMergeCase>().merge(
                ownerId: _sender,
                phantomId: person,
                userId: _otherUser,
                origin: PhantomMergeOrigin.manualLink.code,
              );
              expect(merge, isA<PhantomMerged>());
              final delivered = await getIt<PhantomForwardDeliveryCase>()
                  .confirmForward(
                    senderId: _sender,
                    id: forward,
                    mergeId: (merge as PhantomMerged).mergeId,
                  );
              expect(delivered.deliveredRecipientIds, [_otherUser]);
              await fixtures.expectDelivered(requestId, recipient: _otherUser);
              expectPlainOpen(await preview(), 'invalid');
              expectPlainOpen(await preview(cookie: cookie), 'invalid');
            } else {
              expectPlainOpen(await preview(cookie: cookie), 'available');
            }

            await closeRequest();

            final session = await handler(
              Request(
                'POST',
                Uri.parse('$_origin/api/v2/session/access-token'),
                headers: {'cookie': cookie},
              ),
            );
            final sessionBody = await session.readAsString();
            expect(session.statusCode, 200, reason: sessionBody);
            final token = (jsonDecode(sessionBody) as Map)['access_token'];

            final observed = <String, Map<String, Object?>>{};
            final expected = <String, Matcher>{};
            final getBeacons = <String, Object?>{};
            final openedBeacons = <String, Object?>{};
            for (final (label, link) in [
              ('plain link', plainLink),
              ('Request share link', requestLink),
            ]) {
              final url = link.replace(path: '/api/v2${link.path}/preview');
              for (final (viewer, method, headers) in [
                ('anonymous', 'GET', <String, String>{}),
                ('signed in', 'GET', {'cookie': cookie}),
                ('signed in', 'POST', {'authorization': 'Bearer $token'}),
              ]) {
                final response = await handler(
                  Request(method, url, headers: headers),
                );
                final body = await response.readAsString();
                expect(response.statusCode, 200, reason: '$method $url: $body');
                final payload = jsonDecode(body) as Map<String, Object?>;
                final key = '$label, $viewer, $method';
                observed[key] = payload;
                if (viewer == 'signed in') {
                  final beacons = method == 'POST' ? openedBeacons : getBeacons;
                  beacons[label] = payload['beacon'];
                }
                expected[key] = allOf([
                  containsPair(
                    'callerStatus',
                    viewer == 'anonymous' ? 'anonymous' : 'existing-user',
                  ),
                  if (delivery == 'manual link')
                    containsPair('codeStatus', isNot('invalid')),
                  containsPair(
                    'beacon',
                    allOf(
                      containsPair('id', requestId),
                      containsPair('title', _title),
                      containsPair('lapsed', true),
                    ),
                  ),
                ]);
              }
            }
            expect(
              openedBeacons,
              getBeacons,
              reason: 'Opened POST should return the full signed-in GET beacon',
            );
            for (final entry in expected.entries) {
              expect(observed[entry.key], entry.value, reason: entry.key);
            }
          });
        }

        group('A used Request invite opened by another account', () {
          late Uri previewUrl;

          setUp(() async {
            final link = await shareRequest();
            code = await ensureContactInvite();
            expect(link.path, '/invite/$code');
            expect(link.queryParameters, {'r': requestId});
            previewUrl = link.replace(path: '/api/v2${link.path}/preview');
            await deliverThroughSignup(recordForward: false);
          });

          String accessToken(String account) =>
              getIt<AuthCase>().issueAccessToken(account).rawToken;

          Future<Map<String, Object?>> signedInPreview(
            String method,
            String token,
          ) async {
            final response = await handler(
              Request(
                method,
                previewUrl,
                headers: {'authorization': 'Bearer $token'},
              ),
            );
            final body = await response.readAsString();
            expect(response.statusCode, 200, reason: body);
            return jsonDecode(body) as Map<String, Object?>;
          }

          Future<void> expectClosedForViewer(
            Map<String, Object?> result,
          ) async {
            expect(result, containsPair('suggestedAction', 'consumed'));
            expect(result, containsPair('phantomInvite', true));
            await expectClosedPreview(
              result,
              codeStatus: 'consumed',
              callerStatus: 'existing-user',
            );
          }

          test('shows the closure only once the Request has closed', () async {
            final viewerToken = accessToken(_otherUser);
            final open = await signedInPreview('GET', viewerToken);
            expect(open, containsPair('codeStatus', 'consumed'));
            expect(open, isNot(contains('beacon')));

            await closeRequest();
            await expectClosedPreview(
              await preview(requestContext: requestId),
              codeStatus: 'consumed',
              callerStatus: 'anonymous',
            );
            await expectClosedPreview(
              await signedInPreview(
                'GET',
                accessToken(await fixtures.invitedAccount(code)),
              ),
              codeStatus: 'consumed',
              callerStatus: 'existing-user',
            );
            final closed = await signedInPreview('GET', viewerToken);
            await getIt<UserBlockCase>().block(
              blockerId: _otherUser,
              blockedId: _sender,
              cascadeMode: 0,
            );
            final blocked = await signedInPreview('GET', viewerToken);
            expect(blocked, containsPair('codeStatus', 'blocked'));
            expect(blocked, containsPair('suggestedAction', 'blocked'));
            expect(blocked, isNot(contains('beacon')));

            await expectClosedForViewer(closed);
          });

          test(
            'opening the preview shows closure without connecting the viewer',
            () async {
              await closeRequest();
              final joiner = await fixtures.invitedAccount(code);
              expect(joiner, isNot(anyOf(_sender, _otherUser)));
              await fixtures.expectDelivered(requestId, recipient: joiner);
              final opened = await signedInPreview(
                'POST',
                accessToken(_otherUser),
              );
              expect(await fixtures.invitedAccount(code), joiner);
              await fixtures.expectDelivered(requestId, recipient: joiner);
              await fixtures.expectNoViewerDeliveryOrFriendship(requestId);
              await expectClosedForViewer(opened);
            },
          );

          test(
            'landing and app show the closure in English and Russian',
            () async {
              await closeRequest();
              final closed = await signedInPreview(
                'GET',
                accessToken(_otherUser),
              );
              final wire = jsonEncode({
                'link': '/invite/$code?r=$requestId',
                'inviterName': _inviterName,
                'title': _title,
                'preview': closed,
              });
              const testName =
                  'a signed-in viewer sees the closure on a used Request invite';
              final landing = await Process.run(
                'timeout',
                [
                  '10s',
                  'node',
                  '--test',
                  '--test-name-pattern=$testName',
                  'test/reopen_used_request_invite_test.mjs',
                ],
                workingDirectory: '../landing',
                environment: {'TENTURA_USED_REQUEST_INVITE': wire},
              );
              final client = await Process.run(
                'timeout',
                [
                  '150s',
                  'flutter',
                  'test',
                  '--no-pub',
                  '--reporter=expanded',
                  '--dart-define=ENV=test',
                  '--dart-define-from-file=env/test.env',
                  '--dart-define=TENTURA_USED_REQUEST_INVITE=$wire',
                  '--plain-name=$testName',
                  'test/features/invitation/reopen_used_request_invite_test.dart',
                ],
                workingDirectory: '../client',
              );
              expect(
                [landing.exitCode, client.exitCode],
                [0, 0],
                reason:
                    'Landing:\n${landing.stdout}${landing.stderr}'
                    '\nClient:\n${client.stdout}${client.stderr}',
              );
            },
            skip: !_checkRendering,
            timeout: const Timeout(Duration(minutes: 4)),
          );
        });
      });

      test(
        'closed Request preview on a used signup link for a signed-out visitor',
        () async {
          final cookie = await deliverThroughSignup();
          final open = await preview(requestContext: requestId);
          expect(open, containsPair('codeStatus', 'consumed'));
          expectOpenOrAbsent(open);

          await closeRequest();
          final recipient = await preview(
            requestContext: requestId,
            cookie: cookie,
          );
          await expectClosedPreview(
            recipient,
            codeStatus: 'consumed',
            callerStatus: 'existing-user',
          );
          final closed = await preview(requestContext: requestId);
          await expectClosedPreview(
            closed,
            signedOutCode: code,
            codeStatus: 'consumed',
            callerStatus: 'anonymous',
          );
        },
      );

      for (final signedIn in [false, true]) {
        test(
          'closed Request preview on an unused link after delivery to someone '
          'else for ${signedIn ? 'an existing member' : 'a signed-out visitor'}',
          () async {
            final otherPerson = await fixtures.person('Riley');
            final unusedCode = await fixtures.invite(
              person: otherPerson,
              name: 'Riley',
            );
            await fixtures.forward(otherPerson, requestId);
            final cookie = signedIn ? await existingUserCookie() : null;
            Future<Map<String, Object?>> openUnusedLink() => preview(
              inviteCode: unusedCode,
              requestContext: requestId,
              cookie: cookie,
            );

            final pending = await openUnusedLink();
            expect(pending, containsPair('codeStatus', 'available'));
            expect(
              pending,
              containsPair(
                'callerStatus',
                signedIn ? 'existing-user' : 'anonymous',
              ),
            );
            expectOpenOrAbsent(pending);
            await deliverThroughSignup();
            expectOpenOrAbsent(await openUnusedLink());
            await closeRequest();
            await expectClosedPreview(
              await openUnusedLink(),
              signedOutCode: signedIn ? null : unusedCode,
              callerStatus: signedIn ? 'existing-user' : 'anonymous',
            );
          },
        );
      }

      test('QA signup retains the Request in the invite return URL', () async {
        await fixtures.forward(person, requestId);
        final signup = await qaSignup('qa-redirect@example.test');
        expectInviteReturn(signup.redirect);
      });

      test(
        'the invite return previews the delivered Request for its recipient',
        () async {
          await fixtures.forward(person, requestId);
          final signup = await qaSignup('qa-preview@example.test');
          // The test graph disables the background worker. Process the
          // queued merge so the preview actually follows delivery.
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'invite-preview-test',
            clock: DateTime.timestamp,
          );
          final result = await preview(
            requestContext: signup.redirect.queryParameters['r'],
            cookie: signup.cookie,
          );
          expect(result, containsPair('codeStatus', 'consumed'));
          expect(result, containsPair('callerStatus', 'existing-user'));
          expect(result, containsPair('phantomInvite', true));
          expect(
            result,
            containsPair(
              'beacon',
              allOf(
                containsPair('id', requestId),
                containsPair('lapsed', false),
              ),
            ),
          );
        },
      );

      test(
        'the recipient sees a delivered Request as lapsed after closure',
        () async {
          await fixtures.forward(person, requestId);
          final signup = await qaSignup('qa-closed-preview@example.test');
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'invite-preview-test',
            clock: DateTime.timestamp,
          );
          expectInviteReturn(signup.redirect);
          Future<Map<String, Object?>> previewAsRecipient() => preview(
            requestContext: signup.redirect.queryParameters['r'],
            cookie: signup.cookie,
          );

          final delivered = await previewAsRecipient();
          expect(delivered, containsPair('codeStatus', 'consumed'));
          expect(delivered, containsPair('callerStatus', 'existing-user'));
          expect(delivered, _requestPreview(requestId));
          expect(
            delivered,
            containsPair('beacon', containsPair('lapsed', false)),
          );

          await getIt<ClosureCase>().close(
            authorId: _sender,
            beaconId: requestId,
          );
          final request = await getIt<BeaconRepositoryPort>().getBeaconById(
            beaconId: requestId,
          );
          expect(request.status, BeaconStatus.closed);

          final closed = await previewAsRecipient();
          expect(closed, containsPair('codeStatus', 'consumed'));
          expect(closed, containsPair('callerStatus', 'existing-user'));
          expect(
            closed,
            containsPair(
              'beacon',
              allOf(
                containsPair('id', requestId),
                containsPair('lapsed', true),
              ),
            ),
          );
        },
      );

      test(
        'email verification retains the Request in the invite return URL',
        () async {
          const email = 'email-redirect@example.test';
          await fixtures.forward(person, requestId);
          final start = await handler(signupRequest('start', email));
          expect(start.statusCode, 200, reason: await start.readAsString());
          final mail = await handler(
            Request(
              'GET',
              Uri.parse('$_origin/_qa/latest-email').replace(
                queryParameters: {'email': email},
              ),
              headers: {'authorization': 'Bearer $_qaToken'},
            ),
          );
          final body = await mail.readAsString();
          expect(mail.statusCode, 200, reason: body);
          final message = jsonDecode(body) as Map<String, Object?>;
          expect(message, containsPair('found', true));
          final verifyUrl = Uri.parse(message['verifyUrl']! as String);
          final token = verifyUrl.queryParameters['t'];
          expect(token, allOf(isNotNull, isNotEmpty));

          final verification = await handler(
            Request(
              'POST',
              verifyUrl.replace(query: ''),
              headers: {'content-type': 'application/x-www-form-urlencoded'},
              body: 't=${Uri.encodeQueryComponent(token!)}',
            ),
          );
          expect(
            verification.statusCode,
            302,
            reason: await verification.readAsString(),
          );
          expect(verification.headers['set-cookie'], isNotNull);
          expectInviteReturn(
            verifyUrl.resolve(verification.headers['location']!),
          );
        },
      );

      test(
        'Google signup retains the Request in the invite return URL',
        () async {
          await fixtures.forward(person, requestId);
          final start = await handler(
            Request(
              'GET',
              Uri.parse('$_origin/api/auth/google/start').replace(
                queryParameters: {
                  'invite': code,
                  'returnTo': '/invite/$code?r=$requestId',
                },
              ),
            ),
          );
          expect(start.statusCode, 302, reason: await start.readAsString());
          final authorizationUrl = Uri.parse(start.headers['location']!);
          final state = authorizationUrl.queryParameters['state'];
          expect(state, allOf(isNotNull, isNotEmpty));
          final stateCookie = start.headers['set-cookie'];
          expect(stateCookie, isNotNull);

          final callback = await handler(
            Request(
              'GET',
              Uri.parse('$_origin/api/auth/google/callback').replace(
                queryParameters: {'state': state!, 'code': 'provider-code'},
              ),
              headers: {'cookie': stateCookie!.split(';').first},
            ),
          );
          expect(
            callback.statusCode,
            302,
            reason: await callback.readAsString(),
          );
          expect(callback.headers['set-cookie'], contains(kCookieSessionName));
          expectInviteReturn(Uri.parse(callback.headers['location']!));
        },
      );
    });

    group('Posts pending for saved people', () {
      test(
        'anonymous invite preview hides a pending Post but still shows a pending Request',
        () async {
          await fixtures.forward(person, requestId);
          final post = await seedPendingPost(
            fixtures.writer,
            owner: _sender,
            phantoms: [person],
          );
          final uri = Uri.parse(
            '$_origin/api/v2/invite/$code/preview',
          ).replace(queryParameters: {'r': post});
          final reply = await handler(Request('GET', uri));
          final body = await reply.readAsString();
          expect(reply.statusCode, 200, reason: body);
          expect(body, isNot(anyOf(contains(post), contains(pendingPostBody))));
          expect(
            jsonDecode(body),
            allOf(
              containsPair('codeStatus', 'available'),
              containsPair('callerStatus', 'anonymous'),
              containsPair('suggestedAction', 'accept-as-new'),
              isNot(contains('beacon')),
            ),
          );
          expect(
            await preview(requestContext: requestId),
            _requestPreview(requestId),
          );
        },
      );
    });

    test(
      'only the link with Request context includes the pending excerpt',
      () async {
        await fixtures.forward(person, requestId);

        final plain = await preview();
        expect(plain, containsPair('codeStatus', 'available'));
        expect(plain, containsPair('callerStatus', 'anonymous'));
        expect(
          plain,
          containsPair('inviter', containsPair('displayName', _inviterName)),
        );
        expect(plain, containsPair('phantomInvite', true));
        expect(plain, isNot(contains('beacon')));

        expect(
          await preview(requestContext: requestId),
          _requestPreview(requestId),
        );
      },
    );

    test(
      'a different or unknown Request leaves the original preview intact',
      () async {
        await fixtures.forward(person, requestId);
        final unrelated = await fixtures.beacon(title: 'Unrelated Request');
        final plain = await preview();
        expect(plain, isNot(contains('beacon')));

        expect(await preview(requestContext: unrelated), plain);
        expect(await preview(requestContext: generateId('B')), plain);
        expect(
          await preview(requestContext: requestId),
          _requestPreview(requestId),
        );
      },
    );

    for (final state in ['lapsed', 'claimed', 'delivered', 'offered']) {
      test('a $state forward has no Request excerpt', () async {
        final changedRequest = await fixtures.beacon(title: 'Help at the fair');
        await fixtures.forward(person, changedRequest, state: state);
        await fixtures.forward(person, requestId);

        final plain = await preview();
        expect(plain, isNot(contains('beacon')));
        expect(await preview(requestContext: changedRequest), plain);
        expect(
          await preview(requestContext: requestId),
          _requestPreview(requestId),
        );
      });
    }

    test(
      'a pending forward for someone else grants no Request excerpt',
      () async {
        final otherPerson = await fixtures.person('Riley');
        final otherCode = await fixtures.invite(
          person: otherPerson,
          name: 'Riley',
        );
        await fixtures.forward(otherPerson, requestId);

        final plain = await preview();
        expect(plain, isNot(contains('beacon')));
        expect(await preview(requestContext: requestId), plain);
        expect(
          await preview(inviteCode: otherCode, requestContext: requestId),
          _requestPreview(requestId),
        );
      },
    );

    test(
      'closing a Request replaces the live excerpt with its closed title',
      () async {
        await fixtures.forward(person, requestId);
        final open = await preview(requestContext: requestId);
        await fixtures.closeRequest(requestId);
        await fixtures.expectPending(person, requestId);

        final plain = await preview();
        await expectClosedPreview(plain);
        expect(
          plain['beacon'],
          allOf(
            containsPair('description', ''),
            containsPair('snippet', ''),
          ),
        );
        expect(await preview(requestContext: requestId), plain);
        expect(open, _requestPreview(requestId));
      },
    );

    test(
      'the Request excerpt disappears when the sender loses access',
      () async {
        final shared = await fixtures.beacon(author: _otherUser);
        // Stewardship grants content access without an inbound forward.
        await fixtures.addSteward(shared);
        await fixtures.forward(person, shared);
        expect(await fixtures.senderCanRead(shared), isTrue);
        final readable = await preview(requestContext: shared);

        await fixtures.removeSteward(shared);
        expect(await fixtures.senderCanRead(shared), isFalse);
        await fixtures.expectPending(person, shared);
        final plain = await preview();
        expect(plain, isNot(contains('beacon')));
        expect(await preview(requestContext: shared), plain);
        expect(readable, _requestPreview(shared));
      },
    );

    test(
      'the Request excerpt disappears after the invite is consumed',
      () async {
        await fixtures.forward(person, requestId);
        final available = await preview(requestContext: requestId);
        await fixtures.consume(code);
        await fixtures.expectPending(person, requestId);

        final plain = await preview();
        expect(plain, containsPair('codeStatus', 'consumed'));
        expect(plain, isNot(contains('beacon')));
        expect(await preview(requestContext: requestId), plain);
        expect(available, _requestPreview(requestId));
      },
    );

    for (final (kind, label) in [
      (BeaconKind.request, 'Request'),
      (BeaconKind.post, 'Post'),
    ]) {
      test(
        'an ordinary $label invite keeps its own excerpt when given Request context',
        () async {
          await fixtures.forward(person, requestId);
          final ownBeacon = await fixtures.beacon(
            kind: kind,
            title: 'Garden news',
          );
          final ordinaryCode = await fixtures.invite(beaconId: ownBeacon);

          final ordinary = await preview(inviteCode: ordinaryCode);
          expect(
            ordinary,
            containsPair(
              'beacon',
              allOf(
                containsPair('id', ownBeacon),
                containsPair('kind', kind.name),
                containsPair(
                  'description',
                  kind == BeaconKind.post ? _postBody : _description,
                ),
              ),
            ),
          );
          expect(
            await preview(inviteCode: ordinaryCode, requestContext: requestId),
            ordinary,
          );
          expect(
            await preview(requestContext: requestId),
            _requestPreview(requestId),
          );
        },
      );
    }
  }, skip: skip);
}

Matcher _requestPreview(String id) => containsPair(
  'beacon',
  allOf(
    containsPair('id', id),
    containsPair('kind', 'request'),
    containsPair('title', _title),
    containsPair('description', _description),
  ),
);

final class _FakeGoogleProvider implements OidcProviderPort {
  const _FakeGoogleProvider();

  @override
  OidcProviderId get id => OidcProviderId.google;

  @override
  bool get isConfigured => true;

  @override
  Uri buildAuthorizeUri({
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required String nonce,
  }) => Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {'state': state});

  @override
  Future<OidcIdentity> exchangeCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
    required String expectedNonce,
  }) async => const OidcIdentity(sub: 'invite-recipient', name: 'Avery');

  @override
  Future<OidcIdentity> verifyIdToken(
    String idToken, {
    String? expectedNonce,
  }) => throw UnimplementedError();
}

final class _Fixtures {
  const _Fixtures(this.writer);

  final Connection writer;

  Future<void> reset() async {
    await writer.execute('TRUNCATE TABLE public."user" CASCADE');
    for (final (index, id) in [_sender, _otherUser].indexed) {
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
        parameters: {
          'id': id,
          'name': id == _sender ? _inviterName : 'Casey',
          'key': pgTestPublicKey('forwarded-preview', index + 1),
        },
      );
    }
  }

  Future<String> person(String name) async {
    final id = generateId('PH');
    await writer.executeWithOwnerScopes(
      [_sender],
      Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @sender, @name)
'''),
      parameters: {'id': id, 'sender': _sender, 'name': name},
    );
    return id;
  }

  Future<void> connectSenderAndRecipient() => writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@sender, @recipient, 1), (@recipient, @sender, 1)
'''),
    parameters: {'sender': _sender, 'recipient': _otherUser},
  );

  Future<void> expectDelivered(String request, {String? recipient}) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT recipient_id FROM public.beacon_forward_edge
WHERE beacon_id = @request AND sender_id = @sender AND cancelled_at IS NULL
'''),
      parameters: {'request': request, 'sender': _sender},
    );
    expect(rows, hasLength(1));
    if (recipient != null) {
      expect(rows.single.single, recipient);
    } else {
      expect(rows.single.single, isNot(anyOf(_sender, _otherUser)));
    }
  }

  Future<String> invitedAccount(String code) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT invited_id FROM public.invitation
WHERE id = @code AND accepted_at IS NOT NULL
'''),
      parameters: {'code': code},
    );
    expect(rows, hasLength(1));
    expect(rows.single.single, isA<String>());
    return rows.single.single! as String;
  }

  Future<void> expectNoViewerDeliveryOrFriendship(String request) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT 'friendship' FROM public.vote_user
WHERE (subject = @sender AND object = @viewer)
   OR (subject = @viewer AND object = @sender)
UNION ALL
SELECT 'forward' FROM public.beacon_forward_edge
WHERE beacon_id = @request AND recipient_id = @viewer
UNION ALL
SELECT 'delivery' FROM public.phantom_pending_forward
WHERE beacon_id = @request AND recipient_id = @viewer
'''),
      parameters: {'sender': _sender, 'viewer': _otherUser, 'request': request},
    );
    expect(rows, isEmpty);
  }

  Future<String> invite({
    String? person,
    String? beaconId,
    String name = 'Avery',
  }) async {
    final rows = await writer.executeWithOwnerScopes(
      [_sender],
      Sql.named('''
INSERT INTO public.invitation (user_id, phantom_id, addressee_name, beacon_id)
VALUES (@sender, @person, @name, @beacon) RETURNING id
'''),
      parameters: {
        'sender': _sender,
        'person': person,
        'name': person == null ? null : name,
        'beacon': beaconId,
      },
    );
    return rows.single.single! as String;
  }

  Future<String> beacon({
    String author = _sender,
    String title = _title,
    BeaconKind kind = BeaconKind.request,
  }) async {
    final rows = await writer.execute(
      Sql.named('''
INSERT INTO public.beacon
  (user_id, title, description, kind, status, forward_policy, is_discoverable, published_at)
VALUES (@author, @title, @description, @kind, @status, @policy, false, now())
RETURNING id
'''),
      parameters: {
        'author': author,
        'title': kind == BeaconKind.post ? '' : title,
        'description': kind == BeaconKind.post ? '' : _description,
        'kind': kind.value,
        'status': BeaconStatus.open.smallintValue,
        'policy': BeaconForwardPolicyValue.open.value,
      },
    );
    final id = rows.single.single! as String;
    if (kind == BeaconKind.post) {
      final root = generateId('M');
      await writer.execute(
        Sql.named('''
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES (@root, @id, @author, @body)
'''),
        parameters: {
          'root': root,
          'id': id,
          'author': author,
          'body': _postBody,
        },
      );
      await writer.execute(
        Sql.named(
          'UPDATE public.beacon SET post_root_message_id = @root WHERE id = @id',
        ),
        parameters: {'root': root, 'id': id},
      );
    }
    return id;
  }

  Future<String> forward(
    String person,
    String request, {
    String state = 'pending',
  }) async {
    final id = generateId('PF');
    await writer.executeWithOwnerScopes(
      [_sender],
      Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, note, state)
VALUES (@id, @person, @sender, @request, 'For Saturday', @state)
'''),
      parameters: {
        'id': id,
        'person': person,
        'sender': _sender,
        'request': request,
        'state': state,
      },
    );
    return id;
  }

  Future<String> pendingForwardId(String person, String request) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT id FROM public.phantom_pending_forward
WHERE phantom_id = @person AND beacon_id = @request AND state = 'pending'
'''),
      parameters: {'person': person, 'request': request},
    );
    expect(rows, hasLength(1));
    return rows.single.single! as String;
  }

  Future<void> expectPending(String person, String request) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT state FROM public.phantom_pending_forward
WHERE phantom_id = @person AND beacon_id = @request
'''),
      parameters: {'person': person, 'request': request},
    );
    expect(rows.single.single, 'pending');
  }

  Future<void> closeRequest(String request) => writer.execute(
    Sql.named('UPDATE public.beacon SET status = @status WHERE id = @request'),
    parameters: {
      'status': BeaconStatus.closed.smallintValue,
      'request': request,
    },
  );

  Future<void> addSteward(String request) => writer.execute(
    Sql.named('''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES (@request, @sender)
'''),
    parameters: {'request': request, 'sender': _sender},
  );

  Future<bool> senderCanRead(String request) async {
    final rows = await writer.execute(
      Sql.named('SELECT public.beacon_can_read_content(@request, @sender)'),
      parameters: {'request': request, 'sender': _sender},
    );
    return rows.single.single! as bool;
  }

  Future<void> removeSteward(String request) => writer.execute(
    Sql.named(
      'DELETE FROM public.beacon_steward WHERE beacon_id = @request AND user_id = @sender',
    ),
    parameters: {'request': request, 'sender': _sender},
  );

  Future<void> consume(String code) async {
    final rows = await writer.executeWithOwnerScopes(
      [_sender],
      Sql.named('''
UPDATE public.invitation
SET invited_id = @joiner, accepted_at = now(), invite_origin = 'existing_account'
WHERE id = @code RETURNING id
'''),
      parameters: {'joiner': _otherUser, 'code': code},
    );
    expect(rows.single.single, code);
  }
}
