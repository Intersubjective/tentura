import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/port/closure_finalizer_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/email_notification_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/env.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const observedGuideTool = 'tentura_guide';
const devMcpTelemetryPath = '/__test/telemetry';
const devMcpResendCallsPath = '/__test/resend-calls';
const devMcpDeliverEmailPath = '/__test/deliver-email';

// A fresh process lets Env read real environment variables, including absent
// ones, without changing the environment of the Dart test runner.
Future<void> main(List<String> args) async {
  final registry = args.single;
  if (registry == 'observe-resend') {
    final resendCalls = <String>[];
    return http.runWithClient(
      () => _serve(registry, resendCalls: resendCalls),
      () => MockClient((request) async {
        if (request.url != Uri.parse('https://api.resend.com/emails')) {
          throw StateError('Unexpected outgoing request: ${request.url}');
        }
        resendCalls.add(request.body);
        return http.Response('{}', 200);
      }),
    );
  }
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
  List<String>? resendCalls,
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
    case 'observe-closure-sweep':
      final writer = await openWriter();
      await _observeClosureCalls(writer, env);
      context = const {};
    case 'standard':
    case 'capture-telemetry':
    case 'observe-resend':
      context = const {};
    default:
      throw ArgumentError.value(registry, 'registry');
  }
  final router = (await getIt.getAsync<RootRouter>()).routeHandler();
  final server = await shelf_io.serve(
    (request) async {
      if (resendCalls != null &&
          request.requestedUri.path == devMcpResendCallsPath) {
        return Response.ok(jsonEncode(resendCalls));
      }
      if (resendCalls != null &&
          request.method == 'POST' &&
          request.requestedUri.path == devMcpDeliverEmailPath) {
        return _deliverPendingEmail(request, env);
      }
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

// Drive the same server-registered delivery entry points as the worker or
// channel handoff, but await a single pass so tests need no background timer.
Future<Response> _deliverPendingEmail(Request request, Env env) async {
  final params = request.requestedUri.queryParameters;
  switch (params['kind']) {
    case 'digest':
      await getIt<EmailDigestCase>().runDue(
        now: DateTime.timestamp().copyWith(hour: env.emailDigestHour),
      );
    case 'notification':
      final user = params['user']!;
      final pending = await getIt<NotificationOutboxRepositoryPort>()
          .pendingForAccount(user);
      final item = pending.single;
      await getIt<EmailNotificationPort>().considerImmediate(
        recipientUserId: user,
        kind: item.kind,
        beaconId: item.beaconId!,
        channelCollapseKey: params['collapse_key']!,
        title: item.title,
        body: item.body,
        actionUrl: item.actionUrl,
        pushDelivered: false,
      );
    default:
      return Response.badRequest();
  }
  return Response(204);
}

Future<void> _observeClosureCalls(Connection writer, Env env) async {
  // Keep the real database-backed finalizer and sweep. Decorate the finalizer
  // shared by the sweep and the route so even redundant finalize calls count.
  final finalizer = _ObservedFinalizer(writer, getIt<ClosureFinalizerPort>());
  await getIt.unregister<ClosureFinalizerPort>();
  getIt.registerSingleton<ClosureFinalizerPort>(finalizer);
  await getIt.unregister<ClosureRepositoryPort>();
  getIt.registerSingleton<ClosureRepositoryPort>(
    _ObservedClosureRepository(getIt<TenturaDb>(), writer),
  );
  await getIt.unregister<ClosureFinalizeSweepCase>();
  getIt.registerSingleton(
    ClosureFinalizeSweepCase(
        unitOfWork: getIt<MutatingUnitOfWorkPort>(),
        closureRepository: getIt<ClosureRepositoryPort>(),
        finalizer: finalizer,
        env: env,
        logger: Logger('ObservedClosureSweep'),
      )
      ..afterSelect = () async {
        await writer.execute(
          "INSERT INTO public.test_mcp_closure_call (kind) VALUES ('sweep')",
        );
        await writer.execute('''
INSERT INTO public.test_mcp_closure_sweep_observation
  (beacon_id, epoch, status, closes_at, deadline_passed, deadline_recent)
SELECT beacon_id, epoch, status, closes_at, closes_at <= clock_timestamp(),
       closes_at >= clock_timestamp() - interval '1 minute'
FROM public.beacon_closure
''');
      },
  );
}

// Distinguish sharing the deadline writer from reimplementing identical SQL.
final class _ObservedClosureRepository extends ClosureRepository {
  const _ObservedClosureRepository(super._database, this.writer);

  final Connection writer;

  @override
  Future<void> expireLiveEpoch(String beaconId) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.test_mcp_closure_call (kind, beacon_id)
VALUES ('expire', @beacon)
'''),
      parameters: {'beacon': beaconId},
    );
    await super.expireLiveEpoch(beaconId);
  }
}

final class _ObservedFinalizer implements ClosureFinalizerPort {
  _ObservedFinalizer(this.writer, this.delegate);

  final Connection writer;
  final ClosureFinalizerPort delegate;

  @override
  Future<void> finalize({
    required String beaconId,
    required int epoch,
    required FinalizeReason reason,
  }) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.test_mcp_closure_call (kind, beacon_id, epoch, finalize_reason)
VALUES ('finalize', @beacon, @epoch, @reason)
'''),
      parameters: {
        'beacon': beaconId,
        'epoch': epoch,
        'reason': reason.dbValue,
      },
    );
    await delegate.finalize(beaconId: beaconId, epoch: epoch, reason: reason);
  }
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
