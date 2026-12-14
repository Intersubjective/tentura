import 'agent_operation_port.dart';

/// Within the caller's locked Request transaction. A live edge id represents
/// one unused author confirmation, not continuing access to the Request.
abstract interface class ForwardPreapprovalPort {
  Future<void> lockEdge(String edgeId);
  Future<String?> lockLive(
    String beaconId,
    String authorId,
    String recipientId,
  );
  Future<bool> approve(String edgeId, AgentOperationKey? operation);
  Future<bool> carryApproval(String edgeId, String pendingForwardId);
  Future<bool> revoke(String edgeId);
  Future<void> consume(String edgeId);
  Future<String?> lockPendingOfferMessage(String beaconId, String userId);
  Future<bool> lockAuthorizedGrant(String authorId, AgentOperationKey key);
}
