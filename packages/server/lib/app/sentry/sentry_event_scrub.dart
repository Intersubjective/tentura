import 'package:postgres/postgres.dart' show ServerException;
import 'package:sentry/sentry.dart';

import 'sentry_benign_filter.dart';

const _scrubbedHeaderKeys = {
  'authorization',
  'cookie',
  'set-cookie',
  'forwarded',
  'x-forwarded-for',
  'x-real-ip',
};

final _privatePersonOperation = RegExp(
  r'\b(?:phantom(?:CreateBatch|Create|Update|Delete|InviteEnsure|InviteRotate|Link|Unmerge|HintDismiss)'
  r'|personNote(?:Search|Upsert|Delete)?|personPrivateAvatar(?:Upload|Delete))\b',
  caseSensitive: false,
);

Breadcrumb? scrubPrivatePersonBreadcrumb(Breadcrumb? breadcrumb, Hint _) {
  if (breadcrumb == null) return null;

  final operationName = breadcrumb.data?['operationName'];
  final operation =
      (operationName is String
          ? _privatePersonOperation.firstMatch(operationName)
          : null) ??
      _privatePersonOperation.firstMatch(breadcrumb.message ?? '');
  if (operation == null) return breadcrumb;

  // Either payload field can contain variables, so retain only the known
  // operation name and the breadcrumb's metadata.
  return Breadcrumb(
    message: operation.group(0),
    timestamp: breadcrumb.timestamp,
    category: breadcrumb.category,
    level: breadcrumb.level,
    type: breadcrumb.type,
  );
}

SentryEvent? scrubAndFilterSentryEvent(SentryEvent event, Hint hint) {
  final postgresError = _postgresError(event);
  if (postgresError != null) {
    final scrubbed = _scrubPostgresEvent(event, postgresError);
    return isBenignSentryEvent(scrubbed, hint) ? null : scrubbed;
  }
  if (isBenignSentryEvent(event, hint)) {
    return null;
  }
  _scrubEvent(event);
  return event;
}

SentryTransaction scrubSentryTransaction(
  SentryTransaction transaction,
  Hint _,
) {
  _scrubEvent(transaction);
  return transaction;
}

ServerException? _postgresError(SentryEvent event) {
  if (event.throwable case final ServerException error) {
    return error;
  }
  for (final exception in event.exceptions ?? const <SentryException>[]) {
    if (exception.throwable case final ServerException error) {
      return error;
    }
  }
  return null;
}

SentryEvent _scrubPostgresEvent(SentryEvent event, ServerException error) {
  final operation = event.tags?['graphql.operation'];
  final accountId = event.user?.id;
  final acceptHeaders = {
    for (final header
        in event.request?.headers.entries ?? const <MapEntry<String, String>>[])
      if (header.key.toLowerCase() == 'accept') 'accept': header.value,
  };
  final diagnostics = [
    'PostgreSQL error',
    if (error.code case final code?) 'SQLSTATE=$code',
    if (error.schemaName case final schema?) 'schema=$schema',
    if (error.tableName case final table?) 'table=$table',
    if (error.constraintName case final constraint?) 'constraint=$constraint',
  ];
  // Scope data and exception text can echo a row in several event fields.
  // Build the outgoing event from diagnostic metadata and structured SQL fields.
  return SentryEvent(
    eventId: event.eventId,
    timestamp: event.timestamp,
    sdk: event.sdk,
    platform: event.platform,
    release: event.release,
    dist: event.dist,
    environment: event.environment,
    level: event.level,
    transaction: event.transaction,
    throwable: error,
    user: accountId == null ? null : SentryUser(id: accountId),
    request: acceptHeaders.isEmpty
        ? null
        : SentryRequest(headers: acceptHeaders),
    tags: {'graphql.operation': ?operation},
    exceptions: [
      SentryException(
        type: error.runtimeType.toString(),
        value: diagnostics.join(' '),
      ),
    ],
  );
}

void _scrubEvent(SentryEvent event) {
  final request = event.request;
  if (request != null) {
    event.request = _scrubRequest(request);
  }

  final user = event.user;
  if (user != null) {
    event.user = SentryUser(
      id: user.id,
      username: user.username,
    );
  }
}

SentryRequest _scrubRequest(SentryRequest request) => SentryRequest(
  url: request.url,
  method: request.method,
  queryString: request.queryString,
  fragment: request.fragment,
  apiTarget: request.apiTarget,
  headers: sanitizeHttpHeaders(request.headers),
  env: {
    for (final entry in request.env.entries)
      if (entry.key.toUpperCase() != 'REMOTE_ADDR') entry.key: entry.value,
  },
);

Map<String, String> sanitizeHttpHeaders(Map<String, String> headers) {
  final sanitized = <String, String>{};
  for (final entry in headers.entries) {
    if (_scrubbedHeaderKeys.contains(entry.key.toLowerCase())) {
      sanitized[entry.key] = '[Filtered]';
    } else {
      sanitized[entry.key] = entry.value;
    }
  }
  return sanitized;
}

/// Attaches sanitized HTTP request metadata to every event on a request hub.
final class SentryRequestEventProcessor implements EventProcessor {
  SentryRequestEventProcessor(this.request);

  final SentryRequest request;

  @override
  SentryEvent? apply(SentryEvent event, Hint hint) {
    return event..request = event.request ?? request;
  }
}
