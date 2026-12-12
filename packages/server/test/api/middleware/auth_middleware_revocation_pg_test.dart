@Tags(['pg'])
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/middleware/auth_middleware.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/access_jwt_pg_harness.dart';
import '../../support/disposable_pg_target.dart';

const _account = AccessJwtPgHarness.accountId;
const _profile = '/api/v2/accounts/me/profile';
const _graphql = '/api/v2/graphql';
const _query = '{"query":"{ __typename }"}';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_HTTP_ACCESS_JWT_TEST_DB',
    defaultNamePrefix: 'tentura_test_http_access_jwt',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('HTTP access tokens', skip: skip, () {
    late AccessJwtPgHarness harness;

    setUpAll(() async {
      harness = await AccessJwtPgHarness.start(target);
    });

    Future<void> expectGraphqlAccess(String jwt) async {
      final reply = await harness.request(
        'POST',
        _graphql,
        bearer: jwt,
        body: _query,
      );
      final body = await reply.readAsString();
      expect(reply.statusCode, 200, reason: body);
      expect(jsonDecode(body), {
        'data': {'__typename': 'Query'},
      });
    }

    Future<void> expectGraphqlRejection(String jwt) async {
      var readBody = false;
      Stream<List<int>> body() async* {
        readBody = true;
        yield utf8.encode(_query);
      }

      final reply = await harness.request(
        'POST',
        _graphql,
        bearer: jwt,
        body: body(),
      );
      expect(
        (status: reply.statusCode, readBody: readBody),
        (status: 401, readBody: false),
        reason:
            'Reject the Bearer before the GraphQL handler reads the request',
      );
    }

    test(
      'a legacy bearer admits GraphQL without reading revocation tables',
      () async {
        final token = getIt<AuthCase>().issueAccessToken(_account).rawToken;
        expect(_claims(token).keys, isNot(anyElement(anyOf('sid', 'cid'))));

        await harness.writer.runTx((transaction) async {
          await transaction.execute('''
LOCK TABLE public.account_session, public.account_credential
IN ACCESS EXCLUSIVE MODE
''');
          await expectGraphqlAccess(token).timeout(
            const Duration(seconds: 5),
            onTimeout: () =>
                fail('Legacy JWT admission waited on revocation tables'),
          );
        });
      },
    );

    test(
      'a revoked bearer cannot mint a session on a bearer-only route',
      () async {
        final issued = await harness.issue(
          credentialId: await harness.addCredential(),
        );
        await harness.logout(issued.cookie);

        final reply = await harness.request(
          'POST',
          '/api/v2/session/from-bearer',
          bearer: issued.jwt,
        );

        expect(reply.statusCode, 401);
      },
    );

    test('logout invalidates an already-issued GraphQL bearer', () async {
      final issued = await harness.issue(
        credentialId: await harness.addCredential(),
      );

      await harness.logout(issued.cookie);

      await expectGraphqlRejection(issued.jwt);
    });

    test(
      'a removed credential invalidates GraphQL access even with a live session',
      () async {
        final credential = await harness.addCredential();
        final issued = await harness.issue(credentialId: credential);
        expect(_claims(issued.jwt), containsPair('cid', credential));

        // Isolate the credential check. A direct delete clears the FK while
        // leaving the session live, as demonstrated by another cookie exchange.
        await harness.deleteCredential(credential);
        final exchange = await harness.request(
          'POST',
          '/api/v2/session/access-token',
          cookie: issued.cookie,
        );
        expect(exchange.statusCode, 200);

        await expectGraphqlRejection(issued.jwt);
      },
    );

    test('an expired unrevoked session invalidates GraphQL access', () async {
      final issued = await harness.issue(
        credentialId: await harness.addCredential(),
      );
      final expired = await harness.writer.execute(
        Sql.named('''
UPDATE public.account_session
SET expires_at = now() - interval '1 minute'
WHERE id = @id AND revoked_at IS NULL
RETURNING id
'''),
        parameters: {'id': _claims(issued.jwt)['sid']},
      );
      expect(expired, hasLength(1));

      await expectGraphqlRejection(issued.jwt);
    });

    test(
      'a session-only bearer loses GraphQL access when its session is revoked',
      () async {
        final issued = await harness.issue();
        expect(_claims(issued.jwt), contains('sid'));
        expect(_claims(issued.jwt), isNot(contains('cid')));

        await harness.logout(issued.cookie);

        await expectGraphqlRejection(issued.jwt);
      },
    );

    test(
      'a credential-only bearer loses GraphQL access when its credential is removed',
      () async {
        final credential = await harness.addCredential();
        final issued = await harness.issue(credentialId: credential);
        final original = JWT.decode(issued.jwt);
        final token = JWT(
          _claims(issued.jwt)..remove('sid'),
          subject: original.subject,
          issuer: original.issuer,
        ).sign(target.databaseEnv.privateKey, algorithm: JWTAlgorithm.EdDSA);
        expect(_claims(token), containsPair('cid', credential));
        expect(_claims(token), isNot(contains('sid')));

        await harness.deleteCredential(credential);

        await expectGraphqlRejection(token);
      },
    );

    test(
      'a live session and an existing credential authorize GraphQL and profile as the bearer account',
      () async {
        final credential = await harness.addCredential();
        final issued = await harness.issue(credentialId: credential);
        expect(_claims(issued.jwt), contains('sid'));
        expect(_claims(issued.jwt), containsPair('cid', credential));

        await expectGraphqlAccess(issued.jwt);
        final claims = getIt<AuthMiddleware>().extractJwtClaims(
          (request) =>
              Response.ok((request.context[kContextJwtKey]! as JwtEntity).sub),
        );
        final subject = await claims(
          Request(
            'POST',
            Uri.parse('http://localhost$_graphql'),
            headers: {'authorization': 'Bearer ${issued.jwt}'},
          ),
        );
        expect(subject.statusCode, 200);
        expect(await subject.readAsString(), _account);

        final profile = await harness.request(
          'GET',
          _profile,
          bearer: issued.jwt,
        );
        final body = await profile.readAsString();
        expect(profile.statusCode, 200, reason: body);
        expect(jsonDecode(body), containsPair('id', _account));
      },
    );

    for (final withCookie in [false, true]) {
      test(
        withCookie
            ? 'a revoked bearer cannot fall back to a live session cookie'
            : 'a revoked bearer cannot continue anonymously on an optional session route',
        () async {
          final issued = await harness.issue();
          final cookie = withCookie ? (await harness.issue()).cookie : null;
          await harness.logout(issued.cookie);
          var calls = 0;
          final route = getIt<AuthMiddleware>().extractJwtOrSessionClaims((
            request,
          ) {
            calls++;
            final jwt = request.context[kContextJwtKey] as JwtEntity?;
            return Response.ok(jwt?.sub ?? 'anon');
          });
          Future<Response> send({String? bearer}) async => route(
            Request(
              'GET',
              Uri.parse('http://localhost/api/v2/invite/code/preview'),
              headers: {
                if (bearer != null) 'authorization': 'Bearer $bearer',
                if (cookie != null) 'cookie': harness.cookieHeader(cookie),
              },
            ),
          );
          final control = await send();
          expect(control.statusCode, 200);
          expect(await control.readAsString(), withCookie ? _account : 'anon');
          expect(calls, 1);

          final rejected = await send(bearer: issued.jwt);
          expect(
            (status: rejected.statusCode, handlerCalls: calls),
            (status: 401, handlerCalls: 1),
          );
        },
      );
    }
  });
}

Map<String, Object?> _claims(String token) =>
    Map<String, Object?>.from(JWT.decode(token).payload as Map);
