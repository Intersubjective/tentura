// Loopback server for the client's invite revocation journey. All GraphQL
// reads and writes share the same disposable database.
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';

import 'disposable_pg_target.dart';
import 'hasura_pg_jwt_keys.dart';
import 'isolated_hasura_session.dart';
import 'pg_test_public_keys.dart';
import 'session_database_di_harness.dart';

const _owner = 'U000000000042';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PLACEHOLDER_INVITE_TRANSPORT_TEST_DB',
    defaultNamePrefix: 'tentura_test_placeholder_invite_transport',
  );
  final pg = await setUpDisposablePgWriter(
    target: target,
    createPgmer2Extension: true,
  );
  HttpServer? server;
  IsolatedHasuraSession? hasura;
  try {
    final keys = loadJwtKeysForHasuraPgTests();
    final db = target.databaseEnv;
    await configureSessionDatabaseTestGraph(
      Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicOrigin: 'http://127.0.0.1:2080',
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        publicKey: keys.publicKey,
        privateKey: keys.privateKey,
        printEnv: false,
        isDebugModeOn: false,
      ),
    );
    await _seed(pg.writer);
    final hasuraSession = hasura = await IsolatedHasuraSession.start(
      databaseEnv: db,
      jwtPublicPem: keys.publicKey,
    );
    await hasuraSession.applyRepoMetadata();
    final route = (await getIt.getAsync<RootRouter>()).routeHandler();
    final token = getIt<AuthCase>().issueAccessToken(_owner).rawToken;
    final shutdown = Completer<void>();
    server = await shelf_io.serve(
      (request) async {
        switch (request.url.path) {
          case 'close':
            return Response.ok(_closingBody(shutdown));
          case 'api/v1/graphql':
            final result = await http.post(
              Uri.parse('${hasuraSession.baseUrl}/v1/graphql'),
              headers: {
                'content-type': 'application/json',
                'authorization': 'Bearer $token',
              },
              body: await request.readAsString(),
            );
            return Response(
              result.statusCode,
              body: result.body,
              headers: {'content-type': 'application/json'},
            );
          case 'api/v2/graphql':
            return route(
              request.change(headers: {'authorization': 'Bearer $token'}),
            );
          default:
            return Response.notFound(request.url.path);
        }
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    stdout.writeln('TENTURA_RECEIPT_TRANSPORT {"ready": ${server.port}}');
    await shutdown.future;
    await server.close();
  } finally {
    await server?.close(force: true);
    await hasura?.stop();
    await getIt.reset();
    await tearDownDisposablePgWriter(session: pg);
  }
}

Stream<List<int>> _closingBody(Completer<void> shutdown) async* {
  yield const [];
  shutdown.complete();
}

Future<void> _seed(Connection writer) async {
  await writer.execute(
    Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@owner, 'Owner', @key)
'''),
    parameters: {'owner': _owner, 'key': pgTestPublicKey('invite-revoke', 1)},
  );
  await writer.execute(
    Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, forward_policy, is_discoverable, published_at)
VALUES ('B000000000042', @owner, 'Fix the bike', '', 0, @policy, false, now())
'''),
    parameters: {
      'owner': _owner,
      'policy': BeaconForwardPolicyValue.open.value,
    },
  );
}
