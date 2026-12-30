import 'dart:async';

import 'package:ferry/ferry.dart' as gql show ServerException;
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/app/sentry/report_sentry_message.dart';
import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/exception/parallel_wait_failure.dart';
import 'package:tentura/domain/exception/server_exception.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';

import 'accordion_expansion.dart';

enum ScreenLoadErrorKind {
  /// Offline, or the request timed out (including a timeout wrapped by a
  /// parallel desk read).
  network,

  /// The in-flight read was aborted. A retry of this kind is not a Sentry
  /// issue; the attempt that gives up is.
  cancelled,

  session,
  permissions,

  /// The server was unavailable (HTTP 5xx, 408, 429). A retry of this kind is
  /// not a Sentry issue; the attempt that gives up is.
  unavailable,

  /// The server answered with a GraphQL error.
  server,

  /// A parse, mapping, or other non-transient failure.
  unknown,
}

final class ScreenLoadErrorDetails {
  const ScreenLoadErrorDetails({
    required this.kind,
    required this.title,
    required this.message,
    required this.supportRef,
    this.detail,
  });

  final ScreenLoadErrorKind kind;
  final String title;
  final String message;
  final String supportRef;
  final String? detail;
}

ScreenLoadErrorDetails describeScreenLoadError({
  required Object error,
  required L10n l10n,
}) {
  final cause = _unwrapLoadError(error);
  final kind = _classifyFlat(cause);
  final detail = _errorDetail(error);
  final supportRef = _supportRefFor(error);
  return ScreenLoadErrorDetails(
    kind: kind,
    title: _titleFor(kind, l10n),
    message: _messageFor(kind, cause, l10n),
    detail: detail,
    supportRef: supportRef,
  );
}

void logScreenLoadError({
  required String label,
  required Object error,
  required ScreenLoadErrorDetails details,
  bool willRetry = false,
}) {
  // The re-login prompt's on-screen copy names the account; the diagnostic
  // that goes to the logger and Sentry must not (#1138).
  final redact = error is SessionAccountMismatchException;
  final buffer = StringBuffer()
    ..writeln('[$label] load failed (ref ${details.supportRef})')
    ..writeln('kind=${details.kind.name}')
    ..writeln('title=${details.title}')
    ..writeln(
      redact
          ? 'message=<redacted: account name>'
          : 'message=${details.message}',
    );
  if (!redact && details.detail != null && details.detail!.isNotEmpty) {
    buffer.writeln('detail=${details.detail}');
  }
  // Only a transient attempt that is about to be retried. A GraphQL or parse
  // error never carries this, so it cannot hide behind the retry.
  if (willRetry && isTransientScreenLoadFailure(error)) {
    buffer.writeln('retrying=1');
  }
  buffer.write('error=$error');
  final message = buffer.toString();
  GetIt.I<Logger>().warning(message);
  reportSentryMessage(message);
}

/// One Sentry report per My Work load-failure streak.
///
/// A transient failure (timeout, cancel, offline, server unavailable) is sent
/// once the streak is still failing after one retry — the second consecutive
/// transient failure — or from [reportFinal] if the screen goes away first.
/// [observe] with a null error is a success and starts a new streak. A parse
/// or GraphQL error is sent immediately, still once per streak.
final class ScreenLoadReportGate {
  Object? _error;
  ScreenLoadErrorDetails? _details;
  String? _label;
  var _reported = false;
  var _transientAttempts = 0;

  void observe({
    required String label,
    required Object? error,
    ScreenLoadErrorDetails? details,
  }) {
    if (error == null) {
      _reset();
      return;
    }
    if (identical(error, _error)) return;
    _error = error;
    _label = label;
    if (!isTransientScreenLoadFailure(error)) {
      _details = null;
      _transientAttempts = 0;
      _send(error, details);
      return;
    }
    _details = details;
    _transientAttempts++;
    if (_transientAttempts >= 2) {
      _send(error, details);
    }
  }

  /// The failure still showing when the screen goes away, if this streak has
  /// not already been reported.
  void reportFinal() {
    _send(_error, _details);
  }

  void _send(Object? error, ScreenLoadErrorDetails? details) {
    final label = _label;
    if (error == null || details == null || label == null || _reported) {
      return;
    }
    if (!GetIt.I.isRegistered<Logger>()) return;
    logScreenLoadError(label: label, error: error, details: details);
    _reported = true;
    _details = null;
  }

  void _reset() {
    _error = null;
    _details = null;
    _label = null;
    _reported = false;
    _transientAttempts = 0;
  }
}

/// Timeout, cancelled read, connectivity loss, or the server being unavailable.
/// A parse, mapping, or GraphQL error is not transient.
bool isTransientScreenLoadFailure(Object error) =>
    _isTransientCause(_unwrapLoadError(error));

bool _isTransientCause(Object error) =>
    error is RemoteApiRetryLaterException ||
    _isTransientKind(_classifyFlat(error));

bool _isTransientKind(ScreenLoadErrorKind kind) => switch (kind) {
  ScreenLoadErrorKind.network ||
  ScreenLoadErrorKind.cancelled ||
  ScreenLoadErrorKind.unavailable => true,
  ScreenLoadErrorKind.session ||
  ScreenLoadErrorKind.permissions ||
  ScreenLoadErrorKind.server ||
  ScreenLoadErrorKind.unknown => false,
};

/// Pull a typed read failure out of the wrappers a parallel read leaves
/// around it ([ParallelWaitError], [GraphQLException]). A sibling that is not
/// transient wins, so a mapping error is not reclassified as a timeout.
Object _unwrapLoadError(Object error) {
  if (error is GraphQLException) {
    final inner = error.error;
    if (inner != null && !identical(inner, error)) {
      return _unwrapLoadError(inner);
    }
  }
  if (error case gql.ServerException(originalException: final cause?)) {
    final inner = _unwrapLoadError(cause);
    if (inner is RemoteApiRetryLaterException) return inner;
  }
  final causes = parallelWaitCauses(error);
  if (causes != null && causes.isNotEmpty) {
    Object? firstTransient;
    for (final cause in causes) {
      final inner = _unwrapLoadError(cause);
      if (!_isTransientCause(inner)) {
        return inner;
      }
      firstTransient ??= inner;
    }
    return firstTransient ?? error;
  }
  return error;
}

ScreenLoadErrorKind _classifyFlat(Object error) {
  if (error is AuthSessionLostException ||
      error is SessionAuthRejectedException) {
    return ScreenLoadErrorKind.session;
  }
  if (error is ConnectionUplinkException ||
      error is RequestTimeoutException ||
      error is TimeoutException) {
    return ScreenLoadErrorKind.network;
  }
  if (error is http.RequestAbortedException ||
      error is GraphQLNoDataException) {
    return ScreenLoadErrorKind.cancelled;
  }
  if (error is ServerStatusException) {
    if (error.statusCode == 401 || error.statusCode == 403) {
      return ScreenLoadErrorKind.session;
    }
    if (error.statusCode == 404) {
      return ScreenLoadErrorKind.permissions;
    }
    if (_isUnavailableStatus(error.statusCode)) {
      return ScreenLoadErrorKind.unavailable;
    }
    return ScreenLoadErrorKind.server;
  }
  if (error is RemoteApiRetryLaterException) {
    // The server's admission backoff outlived the read retries: still a
    // server-side condition, not an unknown failure.
    return ScreenLoadErrorKind.server;
  }
  if (error is RemoteApiException) {
    final message = error.message.toLowerCase();
    if (_looksLikePermissionFailure(message)) {
      return ScreenLoadErrorKind.permissions;
    }
    final status = _serverHttpStatus(error.message);
    if (status != null && _isUnavailableStatus(status)) {
      return ScreenLoadErrorKind.unavailable;
    }
    return ScreenLoadErrorKind.server;
  }
  if (error is ServerException) {
    return ScreenLoadErrorKind.server;
  }
  return ScreenLoadErrorKind.unknown;
}

/// HTTP 5xx, 408 and 429: the server did not produce a GraphQL answer.
bool _isUnavailableStatus(int status) =>
    status >= 500 || status == 408 || status == 429;

final _serverHttpStatusPattern = RegExp(r'^Server error \(HTTP (\d+)\)$');

int? _serverHttpStatus(String message) {
  final match = _serverHttpStatusPattern.firstMatch(message.trim());
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

bool _looksLikePermissionFailure(String message) {
  const markers = [
    'permission',
    'not authorized',
    'unauthorized',
    'access denied',
    'forbidden',
    'not allowed',
  ];
  return markers.any(message.contains);
}

String? _errorDetail(Object error) {
  if (error is RemoteApiException) {
    final trimmed = error.message.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (error is ServerStatusException) {
    return 'HTTP ${error.statusCode}';
  }
  if (error is Localizable) {
    // Localized copy already fills [ScreenLoadErrorDetails.message]; English
    // [toEn] must not surface as a second line in RU (#1503).
    return null;
  }
  if (parallelWaitCauses(error) case final causes? when causes.isNotEmpty) {
    return [
      error.toString(),
      for (final cause in causes) ?_errorDetail(cause),
    ].join('\n');
  }
  final raw = error.toString().trim();
  return raw.isEmpty ? null : raw;
}

String _supportRefFor(Object error) {
  final stamp = DateTime.now().toUtc().millisecondsSinceEpoch % 1000000;
  final typeHash = error.runtimeType.hashCode.abs() % 1000;
  return 'E${stamp.toString().padLeft(6, '0')}${typeHash.toString().padLeft(3, '0')}';
}

String _titleFor(ScreenLoadErrorKind kind, L10n l10n) => switch (kind) {
  ScreenLoadErrorKind.network => l10n.screenLoadErrorNetworkTitle,
  ScreenLoadErrorKind.cancelled => l10n.screenLoadErrorUnknownTitle,
  ScreenLoadErrorKind.session => l10n.screenLoadErrorSessionTitle,
  ScreenLoadErrorKind.permissions => l10n.screenLoadErrorPermissionsTitle,
  ScreenLoadErrorKind.unavailable => l10n.screenLoadErrorServerTitle,
  ScreenLoadErrorKind.server => l10n.screenLoadErrorServerTitle,
  ScreenLoadErrorKind.unknown => l10n.screenLoadErrorUnknownTitle,
};

String _messageFor(ScreenLoadErrorKind kind, Object error, L10n l10n) {
  // Its own sentence («Нет соединения с интернетом») only repeats the title.
  if (error is Localizable &&
      error is! ConnectionUplinkException &&
      (error is! RemoteApiException || error.hasPlainCopy)) {
    return error.toL10n(l10n.localeName);
  }
  return switch (kind) {
    ScreenLoadErrorKind.network => l10n.screenLoadErrorNetworkBody,
    ScreenLoadErrorKind.cancelled => l10n.screenLoadErrorUnknownBody,
    ScreenLoadErrorKind.session => l10n.screenLoadErrorSessionBody,
    ScreenLoadErrorKind.permissions => l10n.screenLoadErrorPermissionsBody,
    ScreenLoadErrorKind.unavailable => l10n.screenLoadErrorServerBody,
    ScreenLoadErrorKind.server => l10n.screenLoadErrorServerBody,
    ScreenLoadErrorKind.unknown => l10n.screenLoadErrorUnknownBody,
  };
}

/// One lost connection, one message: while a [ScreenLoadErrorPanel] that
/// says it is on screen, the error SnackBar saying the same is not shown (it
/// also covered the panel's retry button on a phone). The app-wide offline
/// banner stays; it is the status, the panel is the recovery.
abstract final class NetworkErrorPresence {
  static final _panels = <_ScreenLoadErrorPanelState>{};

  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _bar;

  static ScaffoldMessengerState? _messenger;

  /// Whether [error] is already explained by a panel the viewer can see.
  static bool covers(Object error) =>
      _isNetworkFailure(error) && _panels.any((panel) => panel._onScreen);

  /// Remembers a [bar] shown from [context] for [error], so a panel that
  /// appears after it (the usual order: effect first, rebuild next) takes it
  /// down.
  static void track(
    BuildContext context,
    Object error,
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? bar,
  ) {
    if (bar == null || !_isNetworkFailure(error)) return;
    _bar = bar;
    _messenger = resolveSnackBarMessenger(context);
    unawaited(
      bar.closed.then((_) {
        if (identical(_bar, bar)) _bar = null;
      }),
    );
  }

  static bool _isNetworkFailure(Object error) =>
      _classifyFlat(_unwrapLoadError(error)) == ScreenLoadErrorKind.network;

  static void _dismissBar() {
    final bar = _bar;
    _bar = null;
    // A bar gone together with its messenger never reports that it closed.
    if (_messenger?.mounted ?? false) bar?.close();
    _messenger = null;
  }
}

class ScreenLoadErrorPanel extends StatefulWidget {
  const ScreenLoadErrorPanel({
    required this.details,
    required this.onRetry,
    this.onSignInAgain,
    this.showSupportDetails = true,
    super.key,
  });

  final ScreenLoadErrorDetails details;
  final VoidCallback onRetry;
  final VoidCallback? onSignInAgain;

  /// Whether to include the technical reference, copy action and details.
  final bool showSupportDetails;

  @override
  State<ScreenLoadErrorPanel> createState() => _ScreenLoadErrorPanelState();
}

class _ScreenLoadErrorPanelState extends State<ScreenLoadErrorPanel> {
  ScreenLoadErrorDetails get details => widget.details;
  VoidCallback get onRetry => widget.onRetry;
  VoidCallback? get onSignInAgain => widget.onSignInAgain;

  /// A lost-connection panel on the current route of the visible tab.
  bool get _onScreen =>
      mounted &&
      details.kind == ScreenLoadErrorKind.network &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      TickerMode.valuesOf(context).enabled;

  @override
  void initState() {
    super.initState();
    NetworkErrorPresence._panels.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_onScreen) NetworkErrorPresence._dismissBar();
    });
  }

  @override
  void dispose() {
    NetworkErrorPresence._panels.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    final showSignIn =
        details.kind == ScreenLoadErrorKind.session && onSignInAgain != null;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: tt.contentMaxWidth ?? 560,
        ),
        child: SingleChildScrollView(
          padding: tt.cardPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: tt.iconSize * 2,
                color: scheme.error,
              ),
              SizedBox(height: tt.sectionGap),
              Text(
                details.title,
                style: TenturaText.title(scheme.onSurface),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: tt.rowGap),
              Text(
                details.message,
                style: TenturaText.bodyMedium(scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              if (widget.showSupportDetails) ...[
                SizedBox(height: tt.sectionGap),
                Text(
                  l10n.screenLoadErrorSupportRef(details.supportRef),
                  style: TenturaText.bodySmall(scheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ],
              SizedBox(height: tt.sectionGap),
              FilledButton(
                onPressed: onRetry,
                child: Text(l10n.myWorkRetry),
              ),
              if (showSignIn) ...[
                SizedBox(height: tt.rowGap),
                TextButton(
                  onPressed: onSignInAgain,
                  child: Text(l10n.authSessionProblemFixAction),
                ),
              ],
              if (widget.showSupportDetails) ...[
                SizedBox(height: tt.tightGap),
                TextButton(
                  onPressed: () {
                    unawaited(copyTextToClipboard(_clipboardText(l10n)));
                  },
                  child: Text(l10n.copyToClipboard),
                ),
                if (details.detail case final detail?
                    when detail != details.message && detail.isNotEmpty)
                  AccordionExpansionTile(
                    key: ValueKey(detail),
                    id: details.supportRef,
                    framed: false,
                    maintainState: false,
                    title: Text(l10n.beaconDetailsSection),
                    children: [
                      Text(
                        detail,
                        style: TenturaText.bodySmall(scheme.onSurfaceVariant),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _clipboardText(L10n l10n) {
    final buffer = StringBuffer()
      ..writeln(details.title)
      ..writeln(details.message);
    if (details.detail != null && details.detail!.isNotEmpty) {
      buffer.writeln(details.detail);
    }
    buffer.write(l10n.screenLoadErrorSupportRef(details.supportRef));
    return buffer.toString();
  }
}
