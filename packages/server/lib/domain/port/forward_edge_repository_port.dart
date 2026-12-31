import 'package:tentura_server/domain/entity/forward_batch_create_result.dart';
import 'package:tentura_server/domain/entity/forward_edge_entity.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/entity/help_path_node.dart';

abstract class ForwardEdgeRepositoryPort {
  Future<ForwardEdgeEntity?> fetchById(String edgeId);

  Future<bool> existsWithParent(String parentEdgeId);

  Future<void> cancel(String edgeId, String senderId);

  Future<void> updateNote(String edgeId, String senderId, String note);

  Future<void> markAsRead(String edgeId, String recipientId);

  Future<void> create({
    required String beaconId,
    required String senderId,
    required String recipientId,
    required String note,
    String? context,
    String? parentEdgeId,
    String? batchId,
  });

  /// Returns created edges and availability-skipped recipient ids for this batch.
  /// Throws `PostNotOpenException` if a Post is unavailable at insertion.
  ///
  /// [authorInviteWarmFor] is given only by author invitations: it marks the
  /// new edges as such from their insert and says who is a warm invitee, whose
  /// edge is exempt from the ignored-contact sweep (Arch §2.5). Null: ordinary
  /// forwards.
  Future<ForwardBatchCreateResult> createBatch({
    required String beaconId,
    required String senderId,
    required List<String> recipientIds,
    required String batchId,
    required String Function(String recipientId) noteForRecipient,
    String? context,
    String? parentEdgeId,
    Future<void> Function()? onAfterEdgesInserted,
    bool Function(String recipientId)? authorInviteWarmFor,
  });

  Future<List<ForwardEdgeEntity>> fetchByBeaconId(String beaconId);

  /// Every non-cancelled edge of [beaconId] in creation order, read in one
  /// set-wise query: both ends as person nodes for [viewerId] (anonymous
  /// when a block hides them either way) and the recipient's states.
  Future<List<ForwardTreeEdge>> fetchForwardTree({
    required String beaconId,
    required String viewerId,
  });

  /// Those of [beaconIds] whose every live edge [viewerId] may see, read in
  /// one statement. Unknown ids are left out.
  Future<Set<String>> fetchFullChainBeaconIds({
    required String viewerId,
    required Iterable<String> beaconIds,
  });

  /// Recursive ancestor closure for `BeaconHelpOffererForwardPathCase`.
  ///
  /// Seeds the chain on three predicate disjuncts and walks `parent_edge_id`
  /// upwards via a Postgres recursive CTE:
  /// * edges that delivered the beacon to [helpOffererId] (recipient_id),
  /// * edges where [viewerId] is the recipient,
  /// * edges where [viewerId] is the sender.
  ///
  /// Cancelled edges (`cancelled_at IS NOT NULL`) are excluded at every
  /// recursion level so a cancelled mid-chain hop is omitted, mirroring
  /// [fetchByBeaconId]. When the viewer is the beacon author or the
  /// help offerer themselves the viewer-OR clauses match nothing extra and
  /// the result reduces to the help offerer's ancestor closure.
  Future<List<ForwardEdgeEntity>> fetchHelpOffererPathChain({
    required String beaconId,
    required String helpOffererId,
    required String viewerId,
  });

  /// Canonical arrival route using the same ancestor query and arrival-edge
  /// selection as closure. Only blocks mask names when [viewerId] is supplied.
  Future<List<HelpPathNode>> fetchHelpPath({
    required String beaconId,
    required String helperId,
    required String authorId,
    required DateTime offerCreatedAt,
    String? viewerId,
  });

  Future<List<ForwardEdgeEntity>> fetchByRecipientId(
    String recipientId, {
    String? context,
  });

  Future<List<String>> fetchDistinctSenderIdsByBeaconId(String beaconId);

  /// Returns true when [authorId] has forwarded [beaconId] directly to [userId].
  Future<bool> isDirectAuthorForward({
    required String beaconId,
    required String authorId,
    required String userId,
  });

  /// Active inbound edges where [recipientId] is the recipient, newest first.
  Future<List<ForwardEdgeEntity>> fetchActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  });

  /// Whether an active forward to [recipientId] exists that is not an author
  /// invitation.
  Future<bool> hasOrdinaryActiveInboundEdge({
    required String beaconId,
    required String recipientId,
  });

  /// Same predicate as [fetchActiveInboundEdges] with `FOR SHARE` row locks.
  Future<List<ForwardEdgeEntity>> lockActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  });

  /// All edges for a beacon, including cancelled rows.
  Future<List<ForwardEdgeEntity>> fetchAllByBeaconId(String beaconId);

  /// Prior outgoing batches for [senderId] on [beaconId], excluding [batchId].
  /// Cancelled batches count toward first-episode semantics.
  Future<int> countPriorOutgoingBatches({
    required String beaconId,
    required String senderId,
    required String batchId,
  });

  /// Returns an active edge for the same sender/recipient/beacon, if any.
  Future<ForwardEdgeEntity?> findActiveEdge({
    required String beaconId,
    required String senderId,
    required String recipientId,
  });

  /// Invite accept creates the edge under [recipientId] for WS echo suppression.
  Future<void> createForInviteAccept({
    required String beaconId,
    required String senderId,
    required String recipientId,
    String? parentEdgeId,
  });

  /// Recipient ids [senderId] forwarded to within the trailing [withinDays],
  /// including cancelled edges. Keyed on edge `created_at`.
  Future<Set<String>> fetchRecipientIdsForwardedBySenderWithinDays({
    required String senderId,
    required int withinDays,
  });

  /// Claims (`FOR UPDATE SKIP LOCKED`) up to [limit] unanswered ordinary
  /// forwards whose deadline has passed, oldest deadline first, and resolves
  /// each as `openedAndSilent`, `passedOver` or `noEvidence`, judged as of
  /// that deadline. Author invitations and forwards the recipient is Watching
  /// are not claimed. Runs inside the caller's transaction and returns how
  /// many contacts it resolved.
  Future<int> resolveDueContacts({required int limit});

  /// Records `ContactOutcome.cantHelp` on every ordinary forward of [beaconId]
  /// to [recipientId], over any earlier outcome but engaged. Call it BEFORE
  /// writing the rejected inbox status, which alone means a plain dismissal.
  ///
  /// Returns false, changing nothing, when this is no new answer: the Request
  /// is already rejected and no contact was dismissed privately.
  Future<bool> recordCantHelp({
    required String beaconId,
    required String recipientId,
  });
}
