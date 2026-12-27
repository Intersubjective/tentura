import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';

import 'package:tentura_server/domain/entity/forward_batch_create_result.dart';
import 'package:tentura_server/domain/entity/forward_edge_entity.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/entity/help_path_node.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_contact_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/env.dart';

import 'fake_beacon_access_guard.dart';
import 'fake_user_block_repository.dart';
import 'test_attention_harness.dart';

InvitationCase buildTestInvitationCase({
  required InvitationRepositoryPort invitationRepo,
  required UserRepositoryPort userRepo,
  required BeaconRepositoryPort beaconRepo,
  required VoteUserFriendshipLookupPort friendshipLookup,
  required UserContactRepositoryPort contactRepo,
  ForwardEdgeRepositoryPort? forwardEdgeRepo,
  FakeBeaconAccessGuard? guard,
  UserBlockRepositoryPort? userBlockRepository,
  TestAttentionHarness? attention,
  Env? env,
  Logger? logger,
}) {
  final attentionHarness = attention ?? TestAttentionHarness();
  return InvitationCase(
    invitationRepo,
    userRepo,
    beaconRepo,
    friendshipLookup,
    contactRepo,
    guard ?? FakeBeaconAccessGuard(),
    _NoopForwardEdgeRepositoryPort(forwardEdgeRepo),
    userBlockRepository ?? FakeUserBlockRepository(),
    attentionIntents: attentionHarness.intents,
    attention: attentionHarness.transactional,
    env: env ?? Env(environment: Environment.test),
    logger: logger ?? Logger('InvitationCaseTest'),
  );
}

class _NoopForwardEdgeRepositoryPort implements ForwardEdgeRepositoryPort {
  _NoopForwardEdgeRepositoryPort(this._delegate);

  final ForwardEdgeRepositoryPort? _delegate;

  ForwardEdgeRepositoryPort get _d =>
      _delegate ?? _UnimplementedForwardEdgeRepositoryPort();

  @override
  Future<void> cancel(String edgeId, String senderId) =>
      _d.cancel(edgeId, senderId);

  @override
  Future<List<ForwardTreeEdge>> fetchForwardTree({
    required String beaconId,
    required String viewerId,
  }) => _d.fetchForwardTree(beaconId: beaconId, viewerId: viewerId);

  @override
  Future<List<HelpPathNode>> fetchHelpPath({
    required String beaconId,
    required String helperId,
    required String authorId,
    required DateTime offerCreatedAt,
    String? viewerId,
  }) => _d.fetchHelpPath(
    beaconId: beaconId,
    helperId: helperId,
    authorId: authorId,
    offerCreatedAt: offerCreatedAt,
    viewerId: viewerId,
  );

  @override
  Future<int> resolveDueContacts({required int limit}) =>
      _d.resolveDueContacts(limit: limit);

  @override
  Future<Set<String>> fetchFullChainBeaconIds({
    required String viewerId,
    required Iterable<String> beaconIds,
  }) => _d.fetchFullChainBeaconIds(viewerId: viewerId, beaconIds: beaconIds);

  @override
  Future<bool> recordCantHelp({
    required String beaconId,
    required String recipientId,
  }) => _d.recordCantHelp(beaconId: beaconId, recipientId: recipientId);

  @override
  Future<void> create({
    required String beaconId,
    required String senderId,
    required String recipientId,
    required String note,
    String? context,
    String? parentEdgeId,
    String? batchId,
  }) => _d.create(
    beaconId: beaconId,
    senderId: senderId,
    recipientId: recipientId,
    note: note,
    context: context,
    parentEdgeId: parentEdgeId,
    batchId: batchId,
  );

  @override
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
  }) => _d.createBatch(
    beaconId: beaconId,
    senderId: senderId,
    recipientIds: recipientIds,
    batchId: batchId,
    noteForRecipient: noteForRecipient,
    context: context,
    parentEdgeId: parentEdgeId,
    onAfterEdgesInserted: onAfterEdgesInserted,
    authorInviteWarmFor: authorInviteWarmFor,
  );

  @override
  Future<void> createForInviteAccept({
    required String beaconId,
    required String senderId,
    required String recipientId,
    String? parentEdgeId,
  }) => _d.createForInviteAccept(
    beaconId: beaconId,
    senderId: senderId,
    recipientId: recipientId,
    parentEdgeId: parentEdgeId,
  );

  @override
  Future<bool> existsWithParent(String parentEdgeId) =>
      _d.existsWithParent(parentEdgeId);

  @override
  Future<ForwardEdgeEntity?> fetchById(String edgeId) => _d.fetchById(edgeId);

  @override
  Future<List<ForwardEdgeEntity>> fetchActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  }) async => const [];

  @override
  Future<bool> hasOrdinaryActiveInboundEdge({
    required String beaconId,
    required String recipientId,
  }) => _d.hasOrdinaryActiveInboundEdge(
    beaconId: beaconId,
    recipientId: recipientId,
  );

  @override
  Future<List<ForwardEdgeEntity>> lockActiveInboundEdges({
    required String beaconId,
    required String recipientId,
  }) => _d.lockActiveInboundEdges(
    beaconId: beaconId,
    recipientId: recipientId,
  );

  @override
  Future<List<ForwardEdgeEntity>> fetchAllByBeaconId(String beaconId) =>
      _d.fetchAllByBeaconId(beaconId);

  @override
  Future<int> countPriorOutgoingBatches({
    required String beaconId,
    required String senderId,
    required String batchId,
  }) => _d.countPriorOutgoingBatches(
    beaconId: beaconId,
    senderId: senderId,
    batchId: batchId,
  );

  @override
  Future<List<ForwardEdgeEntity>> fetchByBeaconId(String beaconId) =>
      _d.fetchByBeaconId(beaconId);

  @override
  Future<List<ForwardEdgeEntity>> fetchByRecipientId(
    String recipientId, {
    String? context,
  }) => _d.fetchByRecipientId(recipientId, context: context);

  @override
  Future<List<ForwardEdgeEntity>> fetchHelpOffererPathChain({
    required String beaconId,
    required String helpOffererId,
    required String viewerId,
  }) => _d.fetchHelpOffererPathChain(
    beaconId: beaconId,
    helpOffererId: helpOffererId,
    viewerId: viewerId,
  );

  @override
  Future<List<String>> fetchDistinctSenderIdsByBeaconId(String beaconId) =>
      _d.fetchDistinctSenderIdsByBeaconId(beaconId);

  @override
  Future<ForwardEdgeEntity?> findActiveEdge({
    required String beaconId,
    required String senderId,
    required String recipientId,
  }) => _d.findActiveEdge(
    beaconId: beaconId,
    senderId: senderId,
    recipientId: recipientId,
  );

  @override
  Future<bool> isDirectAuthorForward({
    required String beaconId,
    required String authorId,
    required String userId,
  }) => _d.isDirectAuthorForward(
    beaconId: beaconId,
    authorId: authorId,
    userId: userId,
  );

  @override
  Future<void> markAsRead(String edgeId, String recipientId) =>
      _d.markAsRead(edgeId, recipientId);

  @override
  Future<void> updateNote(String edgeId, String senderId, String note) =>
      _d.updateNote(edgeId, senderId, note);

  @override
  Future<Set<String>> fetchRecipientIdsForwardedBySenderWithinDays({
    required String senderId,
    required int withinDays,
  }) => _d.fetchRecipientIdsForwardedBySenderWithinDays(
    senderId: senderId,
    withinDays: withinDays,
  );
}

class _UnimplementedForwardEdgeRepositoryPort
    implements ForwardEdgeRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

// Support file: `dart test` loads every matching path, so it needs a main.
void main() {}
