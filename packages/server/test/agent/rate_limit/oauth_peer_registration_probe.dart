import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../client/agent_client_pg_fixture.dart';
import 'oauth_rate_limit_fixture.dart';

Future<void> main(List<String> args) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  await configureAgentClientTestDependencies(Env(environment: 'test'));
  try {
    final api = (await getIt.getAsync<RootRouter>()).routeHandler();
    final response = await registerClient(
      api,
      peer: args.first,
      forwardedFor: args.length == 2 ? args.last : null,
    );
    print('Registration HTTP ${response.statusCode}');
    await response.readAsString();
  } finally {
    await getIt.reset();
  }
}
