import 'package:freezed_annotation/freezed_annotation.dart';

import 'attention_clear.dart';
import 'attention_feed.dart';
import 'feedback_prompt.dart';

part 'attention_receipt.freezed.dart';

enum AttentionForwardOutcome {
  helping,
  watching,
  notInterested,
  closedBeforeResponse,
  deletedBeforeResponse;

  static AttentionForwardOutcome? fromWire(String? wire) {
    if (wire == null) return null;
    return switch (wire) {
      'helping' => AttentionForwardOutcome.helping,
      'watching' => AttentionForwardOutcome.watching,
      'notInterested' => AttentionForwardOutcome.notInterested,
      'closedBeforeResponse' => AttentionForwardOutcome.closedBeforeResponse,
      'deletedBeforeResponse' => AttentionForwardOutcome.deletedBeforeResponse,
      _ => null,
    };
  }

  String get wireName => switch (this) {
    AttentionForwardOutcome.helping => 'helping',
    AttentionForwardOutcome.watching => 'watching',
    AttentionForwardOutcome.notInterested => 'notInterested',
    AttentionForwardOutcome.closedBeforeResponse => 'closedBeforeResponse',
    AttentionForwardOutcome.deletedBeforeResponse => 'deletedBeforeResponse',
  };
}

sealed class PersonLinkNotice {
  const PersonLinkNotice({required this.phantomId});

  final String phantomId;
}

final class PersonMergedNotice extends PersonLinkNotice {
  const PersonMergedNotice({
    required super.phantomId,
    required this.mergeId,
    this.displayName,
    this.linkedDisplayName,
  });

  final String mergeId;
  final String? displayName;
  final String? linkedDisplayName;
}

final class PersonJoinedNotice extends PersonLinkNotice {
  const PersonJoinedNotice({required super.phantomId});
}

typedef LinkedPersonForwardOffer = ({
  String offerId,
  String mergeId,
  String requestId,
  String requestTitle,
  String name,
  String? recipientId,
});

/// What a receipt about a statement is for.
enum StatementNoticeKind {
  /// Someone wrote about the account, which has yet to decide.
  review,

  /// Someone answered what the account wrote about them.
  response,
}

/// Which revision a statement receipt is about. The receipt itself says
/// nothing of the people, the wording or the answer: those are read with the
/// statement operations, which check access each time.
typedef StatementNotice = ({StatementNoticeKind kind, String revisionId});

@freezed
abstract class AttentionReceipt with _$AttentionReceipt {
  const factory AttentionReceipt({
    required String id,
    required String category,
    required String kind,
    required String priority,
    required String title,
    required String body,
    required String actionUrl,
    required DateTime createdAt,
    required int collapsedCount,
    required String presentationPayloadJson,
    DateTime? seenAt,
    String? beaconId,
    String? coordinationItemId,
    String? actorUserId,
    String? sourceEventKey,
    PersonLinkNotice? personLinkNotice,
    LinkedPersonForwardOffer? linkedPersonForwardOffer,
    StatementNotice? statementNotice,
    // Null on a feedback card that names nobody or cannot be read.
    FeedbackPrompt? feedbackPrompt,
    String? destinationKind,
    String? targetEntityId,
    String? presentationKey,
    String? inAppPreferenceClass,
    required AttentionSurface surface,
    @Default(AttentionItemKind.receipt) AttentionItemKind itemKind,
    AttentionForwardOutcome? forwardOutcome,
    int? forwardCount,
    int? digestCount,
    @Default(false) bool requiresAction,
    String? attentionThreadKey,
    String? settlementKind,
    DateTime? settledAt,
    // The optional axis (D02). Distinct from [seenAt], which keeps meaning
    // "read": a cleared receipt no longer asks for attention.
    DateTime? clearedAt,
    AttentionClearReason? clearReason,
    // History projects lifecycle eligibility; other surfaces are prefiltered.
    @Default(true) bool historyLifecycleEligible,
    // §0.1a — the verbatim `inbox_provenance_data` document on grouped
    // `beacon:` rows. Parsed with `InboxProvenance.parse`; there is no second
    // provenance model.
    String? provenanceJson,
    String? beaconAuthorId,
    String? beaconAuthorName,
    String? beaconAuthorImageId,
    String? beaconImageId,
    DateTime? beaconEndAt,
    bool? allowsForward,
    // The Request the row is about; null when the viewer may not read it.
    String? beaconTitle,
    // The other Request of a linked-request event; null when the viewer may
    // not read it.
    String? relatedBeaconTitle,
    // The beacon kind (0 Request, 1 Post) and, for a Post, its root message:
    // the excerpt and the image attached to it.
    int? beaconKind,
    String? postRootExcerpt,
    String? postRootImageId,
    int? eventTotal,
    int? eventUnseenCount,
    @Default([]) List<AttentionReceipt> eventsPreview,
  }) = _AttentionReceipt;

  const AttentionReceipt._();

  /// The [presentationKey] of the card that asks for feedback.
  static const feedbackCardKey = 'feedback_prompt';

  AttentionReceipt? get latestPreviewEvent {
    AttentionReceipt? latest;
    for (final event in eventsPreview) {
      if (latest == null || event.createdAt.isAfter(latest.createdAt)) {
        latest = event;
      }
    }
    return latest;
  }

  bool get isFeedbackCard => presentationKey == feedbackCardKey;

  bool get isSeen => seenAt != null;
  bool get isCleared => clearedAt != null;
  bool get isLiveObligation => requiresAction && settlementKind == null;

  /// Live obligations the user may clear with Done / Mark done.
  bool get isUserSettleable => isLiveObligation;
}
