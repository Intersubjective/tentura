import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:tentura_server/api/controllers/mcp/mcp_agent_guide.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/sentry/sentry_log_bridge.dart';
import 'package:tentura_server/env.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const observedGuideTool = 'tentura_guide';

// A fresh process lets Env read real environment variables, including absent
// ones, without changing the environment of the Dart test runner.
Future<void> main(List<String> args) async {
  configureServerLogSink(sentryEnabled: false);
  final env = Env(
    publicKey: Env.kJwtPublicKey,
    privateKey: Env.kJwtPrivateKey,
  );
  await configureDependencies(env);
  final router = (await getIt.getAsync<RootRouter>()).routeHandler();
  Future<Connection> openWriter() => Connection.open(
    env.pgEndpoint,
    settings: env.pgEndpointSettings,
  );
  final Map<String, Object> context;
  switch (args.single) {
    case 'confirmation':
      final writer = await openWriter();
      context = ConfirmationPgFixture.registryContext(
        recordEffect: (tool, text) async {
          await writer.execute(
            Sql.named(
              'INSERT INTO public.test_mcp_confirmation_effect '
              '(tool, contact) VALUES (@tool, @contact)',
            ),
            parameters: {'tool': tool, 'contact': text},
          );
        },
      );
    case 'observe-guide':
      final writer = await openWriter();
      final guide = loadMcpAgentGuide().tools[observedGuideTool]!;
      context = {
        ...mcpRegistryContext(),
        'tentura.test.mcpTools': <String, McpTool>{
          observedGuideTool: (
            title: guide.title,
            requiredScopes: guide.requiredScopes,
            readOnlyHint: guide.readOnlyHint,
            openWorldHint: guide.openWorldHint,
            destructiveHint: guide.destructiveHint,
            inputSchema: guide.inputSchema,
            outputSchema: guide.outputSchema,
            invoke: (arguments) async {
              await writer.execute(
                Sql.named(
                  'INSERT INTO public.test_mcp_guide_invocation (arguments) '
                  'VALUES (@arguments::jsonb)',
                ),
                parameters: {'arguments': jsonEncode(arguments)},
              );
              return guide.invoke(arguments);
            },
          ),
        },
      };
    case 'standard':
      context = const {};
    default:
      throw ArgumentError.value(args.single, 'registry');
  }
  final server = await shelf_io.serve(
    (request) => router(request.change(context: context)),
    InternetAddress.loopbackIPv4,
    0,
  );
  stdout.writeln('Test router ready: ${server.port}');
}
