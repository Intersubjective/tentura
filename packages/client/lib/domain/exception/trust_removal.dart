import 'generic_exception.dart';

/// Refusals returned by trust-removing mutations, including block and undo.
enum TrustRemovalWarning {
  lastConnection,
  soleSupport;

  static TrustRemovalWarning? from(Object error) => switch (error) {
    RemoteApiException(code: '1201') => lastConnection,
    RemoteApiException(code: '1202') => soleSupport,
    _ => null,
  };
}
