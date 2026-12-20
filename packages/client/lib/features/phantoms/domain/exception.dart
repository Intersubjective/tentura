/// The invitation was accepted and the account is being linked.
final class PhantomJoiningException implements Exception {
  const PhantomJoiningException();
}

/// The server refused the write before it took effect.
base class PhantomWriteRefusedException implements Exception {
  const PhantomWriteRefusedException(this.cause);

  final Exception cause;

  @override
  String toString() => cause.toString();
}

final class PhantomTieDuplicateException extends PhantomWriteRefusedException {
  const PhantomTieDuplicateException(super.cause);
}

final class PhantomCapReachedException extends PhantomWriteRefusedException {
  const PhantomCapReachedException(super.cause);
}
