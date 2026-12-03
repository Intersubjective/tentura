import 'dart:async';

/// Opt-in observation for the lock gate. Each concurrent caller has its own
/// observer and retry context. Normal server requests have neither.
abstract interface class PostgresObservation {
  static final _observerKey = Object();
  static final _retryKey = Object();

  static PostgresObservation? get current =>
      switch (Zone.current[_observerKey]) {
        final PostgresObservation observer => observer,
        _ => null,
      };

  static Object? get retryGroup => Zone.current[_retryKey];

  static Future<T> run<T>(
    PostgresObservation observer,
    Future<T> Function() action,
  ) => runZoned(action, zoneValues: {_observerKey: observer});

  static Future<T> retrying<T>(Future<T> Function() action) => current == null
      ? action()
      : runZoned(action, zoneValues: {_retryKey: Object()});

  void acquiredBackend(String? pid);
  Future<void> transactionStarted();
  void transactionEnded(Object? retryGroup, Object? error);
}
