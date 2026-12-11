import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:sentry/sentry.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:tentura_server/api/controllers/mcp/mcp_agent_guide.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_registry.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/app/sentry/sentry_event_scrub.dart';
import 'package:tentura_server/app/sentry/sentry_log_bridge.dart';
import 'package:tentura_server/env.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const observedGuideTool = 'tentura_guide';
const devMcpTelemetryPath = '/__test/telemetry';

// A fresh process lets Env read real environment variables, including absent
// ones, without changing the environment of the Dart test runner.
Future<void> main(List<String> args) async {
  final registry = args.single;
  if (registry != 'capture-telemetry') return _serve(registry);

  final lines = <String>[];
  final transport = _RecordingTransport();
  await runZoned(
    () => _serve(registry, logLines: lines, transport: transport),
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
}

Future<void> _serve(
  String registry, {
  List<String>? logLines,
  _RecordingTransport? transport,
}) async {
  const testDsn = 'https://public@example.invalid/1';
  if (transport != null) {
    await Sentry.init((options) {
      options
        ..dsn = testDsn
        ..transport = transport
        ..enableLogs = true
        ..tracesSampleRate = 1
        ..beforeBreadcrumb = scrubPrivatePersonBreadcrumb
        ..beforeSend = scrubAndFilterSentryEvent;
    });
    Logger.root.onRecord.listen((record) {
      logLines!.add(
        '${record.message} ${record.error ?? ''} '
        '${record.stackTrace ?? ''}',
      );
    });
  }
  configureServerLogSink(sentryEnabled: transport != null);
  final env = Env(
    publicKey: Env.kJwtPublicKey,
    privateKey: Env.kJwtPrivateKey,
    publicOrigin: Platform.environment['TEST_MCP_PUBLIC_ORIGIN'],
    sentryDsn: transport == null ? null : testDsn,
  );
  await configureDependencies(env);
  final router = (await getIt.getAsync<RootRouter>()).routeHandler();
  Future<Connection> openWriter() => Connection.open(
    env.pgEndpoint,
    settings: env.pgEndpointSettings,
  );
  final Map<String, Object> context;
  switch (registry) {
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
    case 'capture-telemetry':
      context = const {};
    default:
      throw ArgumentError.value(registry, 'registry');
  }
  final server = await shelf_io.serve(
    (request) async {
      if (transport != null &&
          request.requestedUri.path == devMcpTelemetryPath) {
        if (request.requestedUri.queryParameters.containsKey('flush')) {
          await Sentry.close();
        }
        return Response.ok(
          jsonEncode({'logs': logLines, 'sentry': transport.envelopes}),
        );
      }
      return router(request.change(context: context));
    },
    InternetAddress.loopbackIPv4,
    0,
  );
  stdout.writeln('Test router ready: ${server.port}');
}

final class _RecordingTransport implements Transport {
  final envelopes = <String>[];
  final _options = SentryOptions();

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    envelopes.add(
      await utf8.decoder.bind(envelope.envelopeStream(_options)).join(),
    );
    return envelope.header.eventId;
  }
}
