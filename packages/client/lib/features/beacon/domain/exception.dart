sealed class BeaconException implements Exception {
  const BeaconException([this.message]);

  final Object? message;

  @override
  String toString() => message?.toString() ?? super.toString();
}

final class BeaconFetchException extends BeaconException {
  const BeaconFetchException([super.message]);
}

/// The reader can see the author's name but no longer has Request access.
final class BlockedRequestFetchException extends BeaconFetchException {
  const BlockedRequestFetchException(this.authorName);

  final String authorName;
}

final class BeaconUpdateException extends BeaconException {
  const BeaconUpdateException([super.message]);
}

final class BeaconDeleteException extends BeaconException {
  const BeaconDeleteException([super.message]);
}
