import 'package:tentura/domain/entity/beacon_kind.dart';

/// A personal invite link to share manually with a recipient without an account.
typedef PhantomHandoverLink = ({String phantomId, Uri link});

/// The published Post, its root room message, and any personal invite links.
final class PostPublishResult {
  const PostPublishResult({
    required this.beaconId,
    required this.rootMessageId,
    this.expiresAt,
    this.handoverLinks = const [],
  });

  final String beaconId;

  final String rootMessageId;

  /// Server `expires_at` after publish (UTC), when returned.
  final DateTime? expiresAt;

  final List<PhantomHandoverLink> handoverLinks;
}

/// Publishing a Post draft.
abstract interface class PostPublishPort {
  /// Publishes the draft [beaconId], sends it to [recipientIds] and stores
  /// [body] as the root message; the server moves the attachments saved on
  /// the draft onto it, so nothing is uploaded here. [phantomRecipientIds]
  /// are queued until registration; no invitations are sent automatically.
  Future<PostPublishResult> postPublish({
    required String beaconId,
    required String body,
    required List<String> mentionUserIds,
    required List<int> mentionOffsets,
    required List<int> mentionLengths,
    required List<String> recipientIds,
    required Map<String, String> notes,
    required BeaconForwardPolicyValue forwardPolicy,
    List<String> phantomRecipientIds = const [],
    Duration? lifetime,
  });
}
