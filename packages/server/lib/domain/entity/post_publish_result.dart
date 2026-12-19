/// Outcome of publishing a Post: the Post id and its root room message id.
final class PostPublishResult {
  const PostPublishResult({
    required this.beaconId,
    required this.rootMessageId,
    this.expiresAt,
    this.alreadyPublished = false,
  });

  final String beaconId;
  final String rootMessageId;

  /// An existing root means this call did not deliver to anyone.
  final bool alreadyPublished;

  /// Server `expires_at` after publish (UTC), when known — aligns client clocks
  /// with the lifetime shown after send (#1081).
  final DateTime? expiresAt;
}
