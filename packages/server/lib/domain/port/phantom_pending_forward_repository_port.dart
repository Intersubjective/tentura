import '../entity/phantom_pending_forward.dart';
import 'agent_operation_port.dart';
import 'owner_graph_transaction_port.dart';

abstract interface class PhantomPendingForwardRepositoryPort {
  /// Inserts a pending forward for a person owned by [senderId].
  /// Returns true for an insert or a pre-approval upgrade.
  /// Reuse [id] when retrying the same write.
  Future<bool> record(
    OwnerGraphScope scope, {
    required String id,
    required String phantomId,
    required String senderId,
    required String beaconId,
    required String? parentForwardEdgeId,
    required String note,
    bool preapprove = false,
    AgentOperationKey? agentOperation,
  });

  Future<PhantomPendingForward?> findById({
    required String senderId,
    required String id,
  });

  /// The viewer's sends, or all sends when the viewer authored the Request.
  Future<
    List<
      ({
        String id,
        String phantomId,
        String senderId,
        String displayName,
        PhantomPendingForwardState state,
        String? mergeId,
        bool isAccount,
      })
    >
  >
  listForRequest({
    required String viewerId,
    required String beaconId,
  });

  Future<bool> hasPending({
    required String phantomId,
    required String senderId,
    required String beaconId,
  });

  /// Whether this Request link belongs to the placeholder, in any share state.
  Future<bool> hasRequestShare({
    required String phantomId,
    required String senderId,
    required String beaconId,
  });

  /// Whether this placeholder has a pending Request that the sender already
  /// forwarded directly to this recipient. With [beaconId], match that Request.
  Future<bool> hasPendingRequestAlreadyForwardedTo({
    required String phantomId,
    required String senderId,
    required String recipientId,
    required String? beaconId,
  });

  Future<bool> hasDelivered({
    required String phantomId,
    required String senderId,
    required String beaconId,
    required String recipientId,
  });

  /// The single closed Request associated with the placeholder's shares.
  Future<String?> findClosedRequestShare({
    required String phantomId,
    required String senderId,
  });

  /// A delivered closed Request shared under a manually revoked invite.
  /// Without a Request ID, the association must be unambiguous.
  Future<({String senderId, String beaconId})?> findManualDelivery({
    required String code,
    required String? beaconId,
  });

  /// A blocked opening lapses only [beaconId]; a blocked claim or merge
  /// concerns all pending shares. When supplied, [unclaimedInviteId] must
  /// still belong to this placeholder and be available to claim.
  Future<void> lapseBlocked(
    OwnerGraphScope scope, {
    required String phantomId,
    required String senderId,
    String? beaconId,
    String? unclaimedInviteId,
  });

  /// Returns only invite claims for automatic delivery. Manual offers record
  /// owner attention in the same transaction and return an empty list.
  Future<List<PhantomForwardClaim>> assignForMerge(
    OwnerGraphScope scope, {
    required String phantomId,
    required String senderId,
    required String mergeId,
    required String recipientId,
    required PhantomForwardDeliverySource source,
  });

  Future<List<PhantomForwardClaim>> findClaims();

  Future<void> hideOfferPrompt(
    OwnerGraphScope scope, {
    required String senderId,
    required String beaconId,
    required String id,
    required String mergeId,
  });

  /// Under the sender scope, take the admission locks before the delivery
  /// row lock if this claim carries a pre-approval.
  Future<bool> lockPreapprovedRequest(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  );

  /// Locks the recipient FK parent before delivery locks rows erasure can change.
  Future<void> lockDeliveryRecipient(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  );

  Future<bool> lockParentChain(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
  );

  /// Locks the assigned row and checks whether its merge is still current.
  Future<PhantomForwardClaimTarget?> lockDelivery(
    OwnerGraphScope scope,
    PhantomForwardClaim claim, {
    required PhantomForwardDeliverySource source,
  });

  Future<void> resolve(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
    PhantomForwardResolution resolution, {
    PhantomForwardDeliverySource source =
        PhantomForwardDeliverySource.inviteClaim,
  });

  Future<void> recordJoinerCard(
    OwnerGraphScope scope,
    PhantomForwardClaim claim,
    PhantomForwardDelivery delivery,
  );
}
