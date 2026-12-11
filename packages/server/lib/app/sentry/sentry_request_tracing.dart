import 'dart:async';

import 'package:meta/meta.dart';
import 'package:sentry/sentry.dart';
import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/api/http/dev_login_path.dart';
import 'package:tentura_server/api/http/request_log_sanitizer.dart';
import 'package:tentura_server/env.dart';

import 'sentry_benign_filter.dart';
import 'sentry_db_span.dart';
import 'sentry_event_scrub.dart';
import 'sentry_request_context.dart';
import 'sentry_trace_propagation.dart';

const _excludedPathPrefixes = {
  '/health',
  '/graphiql',
  kPathWebSocketEndpoint,
};

/// The request URI as Sentry may see it: private query values (avatar object
/// keys, QA tokens) are redacted the same way as in the request log.
@visibleForTesting
Uri sentryRequestUri(Uri uri) =>
    Uri.parse(sanitizeRequestLogMessage(uri.toString()));

Middleware sentryRequestTracing({required Env env}) {
  return (Handler innerHandler) {
    return (Request request) async {
      if (!env.isSentryEnabled || !sentryShouldTraceRequest(request)) {
        return innerHandler(request);
      }

      final requestHub = Sentry.clone();
      final traceHeader = parseSentryTraceHeader(
        request.headers['sentry-trace'],
      );
      final baggage = parseSentryBaggageHeader(request.headers['baggage']);
      applyIncomingTraceToHub(requestHub, traceHeader, baggage);

      final txName = '${request.method} ${request.url.path}';
      final txContext = buildHttpServerTransactionContext(
        hub: requestHub,
        transactionName: txName,
        traceHeader: traceHeader,
        baggage: baggage,
      );

      final transaction = requestHub.startTransactionWithContext(
        txContext,
        bindToScope: true,
      );

      final sentryRequest = SentryRequest.fromUri(
        uri: sentryRequestUri(request.requestedUri),
        method: request.method,
        headers: sanitizeHttpHeaders(Map<String, String>.from(request.headers)),
      );

      final clientIp = clientIpFromHeaders(request.headers);
      requestHub.configureScope((scope) {
        scope.addEventProcessor(SentryRequestEventProcessor(sentryRequest));
        if (clientIp != null) {
          scope.setUser(SentryUser(ipAddress: clientIp));
        }
      });

      final sentryContext = SentryRequestContext(
        hub: requestHub,
        transaction: transaction,
        sentryRequest: sentryRequest,
      );

      final enrichedRequest = request.change(
        context: {
          kSentryRequestContextKey: sentryContext,
        },
      );

      try {
        // The request hub is a clone, so `Sentry.getSpan()` cannot see this
        // transaction; hand it to DB-pipeline spans through the zone.
        final response = await runZoned(
          () => innerHandler(enrichedRequest),
          zoneValues: {kSentryParentSpanZoneKey: transaction},
        );
        await sentryContext.enrichFromRequest(enrichedRequest);
        transaction.status = statusFromHttpStatusCode(response.statusCode);
        await transaction.finish();
        return response;
      } on Object catch (error, stackTrace) {
        await sentryContext.enrichFromRequest(enrichedRequest);
        if (error is HijackException) {
          transaction.status = SpanStatus.ok();
          await transaction.finish();
          rethrow;
        }
        transaction
          ..status = SpanStatus.internalError()
          ..throwable = error;
        if (!isBenignServerThrowable(error)) {
          await sentryContext.captureException(error, stackTrace: stackTrace);
        }
        await transaction.finish();
        rethrow;
      }
    };
  };
}

@visibleForTesting
bool sentryShouldTraceRequest(Request request) {
  final path = request.requestedUri.path;
  if (_excludedPathPrefixes.contains(path) || path.startsWith(devLoginPath)) {
    return false;
  }
  return true;
}

SpanStatus statusFromHttpStatusCode(int statusCode) {
  if (statusCode >= 500) {
    return SpanStatus.internalError();
  }
  if (statusCode >= 400) {
    return SpanStatus.invalidArgument();
  }
  return SpanStatus.ok();
}
