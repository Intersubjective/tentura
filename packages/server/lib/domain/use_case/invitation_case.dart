import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/beacon_visibility.dart';
import 'package:tentura_server/domain/coordination/resolve_forward_parent_edge.dart';
import 'package:tentura_server/domain/policy/beacon_forward_policy.dart';
import 'package:tentura_server/domain/policy/post_expiry_policy.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/user_contact_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/invite_accepted_notification_intent.dart';
import 'package:tentura_server/domain/entity/invite_preview_result.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import '_use_case_base.dart';
import 'contact_case.dart';

@Injectable(order: 2)
final class InvitationCase extends UseCaseBase {
  InvitationCase(
    this._invitationRepository,
    this._userRepository,
    this._beaconRepository,
    this._friendshipLookup,
    this._contactRepository,
    this._guard,
    this._forwardEdgeRepository,
    this._userBlockRepository, {
    PostLockPort? postLock,
    BeaconRoomRepositoryPort? room,
    AttentionIntentCase? attentionIntents,
    TransactionalAttentionCase? attention,
    this._pendingForwards,
    this._ownerGraph,
    this._phantomMergeWake = const PhantomMergeWakePort.disabled(),
    required super.env,
    required super.logger,
  }) : _postLock = postLock,
       _room = room,
       _attentionIntents = attentionIntents,
       _attention = attention;

  final InvitationRepositoryPort _invitationRepository;

  final UserRepositoryPort _userRepository;

  final BeaconRepositoryPort _beaconRepository;

  final VoteUserFriendshipLookupPort _friendshipLookup;

  final UserContactRepositoryPort _contactRepository;

  final BeaconAccessGuard _guard;

  final ForwardEdgeRepositoryPort _forwardEdgeRepository;

  final BeaconRoomRepositoryPort? _room;

  final UserBlockRepositoryPort _userBlockRepository;

  final PostLockPort? _postLock;

  final AttentionIntentCase? _attentionIntents;

  final TransactionalAttentionCase? _attention;
  final PhantomMergeWakePort _phantomMergeWake;
  final PhantomPendingForwardRepositoryPort? _pendingForwards;
  final OwnerGraphTransactionPort? _ownerGraph;

  Future<InvitationEntity> create({
    required String userId,
    required String addresseeName,
    String? beaconId,
  }) async {
    if (beaconId == null) {
      return _invitationRepository.create(
        issuerId: userId,
        addresseeName: ContactCase.normalizeOptionalName(addresseeName),
      );
    }
    if (!await _guard.canReadContent(beaconId: beaconId, viewerId: userId)) {
      throw const UnauthorizedException(
        description: 'Issuer cannot read request content',
      );
    }

    Future<InvitationEntity> createForBeacon(BeaconEntity beacon) async {
      if (!beacon.allowsForward ||
          await isExpiredPost(_beaconRepository, beacon)) {
        if (beacon.kind == BeaconKind.post) {
          throw const PostNotOpenException();
        }
        throw const UnauthorizedException(
          description: 'Request does not allow forwarding',
        );
      }
      if (!BeaconForwardPolicy.canForward(beacon: beacon, senderId: userId)) {
        throw const UnauthorizedException(
          description: 'Forwarding is off for this post',
        );
      }
      final inbound = await _forwardEdgeRepository.fetchActiveInboundEdges(
        beaconId: beaconId,
        recipientId: userId,
      );
      return _invitationRepository.create(
        issuerId: userId,
        addresseeName: ContactCase.normalizeOptionalName(addresseeName),
        beaconId: beaconId,
        parentForwardEdgeId: resolveForwardParentEdgeId(
          clientParentEdgeId: null,
          activeInboundEdges: inbound,
          senderId: userId,
          authorId: beacon.author.id,
        ),
      );
    }

    final firstRead = await _beaconRepository.getBeaconById(beaconId: beaconId);
    if (firstRead.kind != BeaconKind.post) return createForBeacon(firstRead);
    return _attention!.runAction(
      actorUserId: userId,
      action: (_) async => createForBeacon(await _postUnderLock(beaconId)),
    );
  }

  /// Reads the Post under its mutation lock in the caller's transaction.
  Future<BeaconEntity> _postUnderLock(String beaconId) async {
    await _postLock!.lockForPostMutation(beaconId);
    return _beaconRepository.getBeaconById(beaconId: beaconId);
  }

  Future<BeaconEntity> _lockPostInvite({
    required InvitationEntity invitation,
    required String beaconId,
    required String userId,
  }) async {
    final beacon = await _postUnderLock(beaconId);
    await _requireUnblockedInvite(invitation, userId);
    if (!beacon.allowsForward ||
        await isExpiredPost(_beaconRepository, beacon)) {
      throw const PostNotOpenException();
    }
    if (!BeaconForwardPolicy.canForward(
      beacon: beacon,
      senderId: invitation.issuer.id,
    )) {
      throw const UnauthorizedException(
        description: 'Forwarding is off for this post',
      );
    }
    return beacon;
  }

  /// Renames the addressee of the caller's own, unconsumed ordinary invite.
  Future<InvitationEntity> update({
    required String invitationId,
    required String userId,
    required String addresseeName,
  }) async => _invitationRepository.updateAddresseeName(
    invitationId: invitationId,
    userId: userId,
    addresseeName: ContactCase.normalizeName(addresseeName),
  );

  Future<InvitationEntity> fetchById({
    required String invitationId,
  }) async {
    final invitation = await _invitationRepository.getById(
      invitationId: invitationId,
    );
    if (invitation == null ||
        invitation.isAccepted ||
        invitation.isExpiredWithTtl(env.invitationTTL)) {
      throw IdNotFoundException(id: invitationId);
    }
    return invitation;
  }

  /// Preview of what [code] means for [callerUserId] (null =
  /// anonymous). Unlike [fetchById] this never throws on a consumed/expired
  /// code — it reports the state so the landing can render before any UI.
  Future<InvitePreviewResult> preview({
    required String code,
    String? callerUserId,
    String? requestId,
    bool opened = false,
    bool recordBlockedOpening = false,
  }) async {
    const invalid = InvitePreviewResult(
      codeStatus: InviteCodeStatus.invalid,
      callerStatus: InviteCallerStatus.anonymous,
    );
    final invitation = await _invitationRepository.getById(invitationId: code);
    if (invitation == null) {
      return await _previewManualDelivery(code, requestId, callerUserId) ??
          invalid;
    }

    final codeStatus = invitation.isAccepted
        ? InviteCodeStatus.consumed
        : invitation.isExpiredWithTtl(env.invitationTTL)
        ? InviteCodeStatus.expired
        : InviteCodeStatus.available;

    if (callerUserId != null &&
        await _isBlockedInvite(invitation, callerUserId)) {
      final recordsOpening = opened || recordBlockedOpening;
      final phantomId = invitation.phantomId;
      final pendingForwards = _pendingForwards;
      if (codeStatus == InviteCodeStatus.available &&
          phantomId != null &&
          pendingForwards != null &&
          (requestId == null || recordsOpening) &&
          await pendingForwards.hasPendingRequestAlreadyForwardedTo(
            phantomId: phantomId,
            senderId: invitation.issuer.id,
            recipientId: callerUserId,
            beaconId: requestId,
          )) {
        return requestId == null
            ? const InvitePreviewResult.previouslySharedRequest()
            : const InvitePreviewResult.blocked();
      }
      if (recordsOpening &&
          codeStatus == InviteCodeStatus.available &&
          requestId != null) {
        await _lapseBlockedInviteForwards(
          invitation,
          callerUserId,
          requestId: requestId,
        );
      }
      return await _isRequestInvite(invitation, requestId)
          ? const InvitePreviewResult.blocked()
          : invalid;
    }

    // Only a Request shared through this personal link can scope its preview.
    // Ignore any other r just like an absent r, without looking up the Post.
    final excerpt = await _previewBeaconForInvite(
      invitation,
      codeStatus,
      invitation.phantomId != null &&
              requestId != null &&
              !await _isRequestInvite(invitation, requestId)
          ? null
          : requestId,
      callerUserId,
    );
    final InvitePreviewBeacon? beacon;
    switch (excerpt) {
      case _BlockedRequestPreview():
        return invalid;
      case _RequestOrPostExcerpt(:final value):
        beacon = value;
      case null:
        beacon = null;
    }

    final result = await _previewResult(
      issuer: invitation.issuer,
      callerUserId: callerUserId,
      codeStatus: codeStatus,
      beacon: beacon,
      phantomInvite: invitation.phantomId != null,
    );
    // Opening the closed-Request dialog uses the invite up (no friendship).
    if (opened &&
        invitation.beaconId != null &&
        callerUserId != null &&
        codeStatus == InviteCodeStatus.available &&
        result.callerStatus == InviteCallerStatus.existingUser &&
        (beacon?.lapsed ?? false)) {
      final accepted = await acceptAsExisting(
        code: code,
        userId: callerUserId,
        previewedLapsed: true,
      );
      // Not claimed: the Request reopened after the status read above, so the
      // invite stays available for the user to confirm again.
      return _previewResult(
        issuer: invitation.issuer,
        callerUserId: callerUserId,
        codeStatus: accepted.isConsumed
            ? InviteCodeStatus.consumed
            : InviteCodeStatus.available,
        beacon: beacon,
        phantomInvite: invitation.phantomId != null,
      );
    }
    return result;
  }

  Future<InvitePreviewResult> _previewResult({
    required UserEntity issuer,
    required String? callerUserId,
    required InviteCodeStatus codeStatus,
    required InvitePreviewBeacon? beacon,
    required bool phantomInvite,
  }) async {
    final InviteCallerStatus callerStatus;
    if (callerUserId == null) {
      callerStatus = InviteCallerStatus.anonymous;
    } else if (callerUserId == issuer.id) {
      callerStatus = InviteCallerStatus.isInviter;
    } else if (!phantomInvite &&
        beacon?.kind != BeaconKind.post &&
        await _friendshipLookup.isReciprocalSubscribe(
          viewerId: callerUserId,
          peerId: issuer.id,
        )) {
      callerStatus = InviteCallerStatus.alreadyFriends;
    } else {
      callerStatus = InviteCallerStatus.existingUser;
    }

    var inviter = issuer;
    if (callerUserId != null && callerUserId != inviter.id) {
      final contactName = await _contactRepository.getName(
        viewerId: callerUserId,
        subjectId: inviter.id,
      );
      if (contactName != null) {
        inviter = inviter.copyWith(displayName: contactName);
      }
    }

    return InvitePreviewResult(
      codeStatus: codeStatus,
      callerStatus: callerStatus,
      inviter: inviter,
      beacon: beacon,
      phantomInvite: phantomInvite,
    );
  }

  Future<InvitePreviewResult?> _previewManualDelivery(
    String code,
    String? requestId,
    String? callerUserId,
  ) async {
    final delivery = await _pendingForwards?.findManualDelivery(
      code: code,
      beaconId: requestId,
    );
    if (delivery == null) return null;
    final (:senderId, :beaconId) = delivery;
    if (callerUserId != null &&
        await _userBlockRepository.isBlockedPair(
          a: callerUserId,
          b: senderId,
        )) {
      return null;
    }

    final BeaconEntity beacon;
    try {
      beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    } on IdNotFoundException {
      return null;
    } on BeaconStructuralOnlyException {
      return null;
    }
    if (beacon.kind != BeaconKind.request ||
        beacon.status != BeaconStatus.closed ||
        await _requestAuthorBlocksCaller(beacon, senderId, callerUserId) ||
        !await _guard.canReadContent(beaconId: beaconId, viewerId: senderId)) {
      return null;
    }
    return _previewResult(
      issuer: await _userRepository.getById(senderId),
      callerUserId: callerUserId,
      codeStatus: InviteCodeStatus.consumed,
      beacon: _lapsedRequest(beacon),
      phantomInvite: true,
    );
  }

  Future<bool> _requestAuthorBlocksCaller(
    BeaconEntity beacon,
    String issuerId,
    String? callerUserId,
  ) async =>
      callerUserId != null &&
      beacon.author.id != issuerId &&
      await _userBlockRepository.isBlockedPair(
        a: callerUserId,
        b: beacon.author.id,
      );

  InvitePreviewBeacon _lapsedRequest(BeaconEntity beacon) =>
      InvitePreviewBeacon.lapsedRequest(id: beacon.id, title: beacon.title);

  Future<bool> _isRequestInvite(
    InvitationEntity invitation,
    String? requestId,
  ) async {
    final beaconId = invitation.beaconId;
    if (beaconId != null) {
      try {
        return await _inviteBeaconKind(beaconId) == BeaconKind.request;
      } on IdNotFoundException {
        return false;
      } on BeaconStructuralOnlyException {
        return false;
      }
    }
    final phantomId = invitation.phantomId;
    final pendingForwards = _pendingForwards;
    return requestId != null &&
        phantomId != null &&
        pendingForwards != null &&
        await pendingForwards.hasRequestShare(
          phantomId: phantomId,
          senderId: invitation.issuer.id,
          beaconId: requestId,
        );
  }

  Future<_InviteExcerpt?> _previewBeaconForInvite(
    InvitationEntity invitation,
    InviteCodeStatus codeStatus,
    String? requestId,
    String? callerUserId,
  ) async {
    final phantomId = invitation.phantomId;
    final pendingForwards = _pendingForwards;
    final beaconId = phantomId == null
        ? invitation.beaconId
        : requestId ??
              await pendingForwards?.findClosedRequestShare(
                phantomId: phantomId,
                senderId: invitation.issuer.id,
              );
    if (beaconId == null) return null;

    String? deliveredTo;
    var pending = false;
    if (phantomId != null) {
      if (pendingForwards == null) return null;
      switch (codeStatus) {
        case InviteCodeStatus.available:
          pending = await pendingForwards.hasPending(
            phantomId: phantomId,
            senderId: invitation.issuer.id,
            beaconId: beaconId,
          );
        case InviteCodeStatus.consumed:
          final recipient = invitation.invited?.id;
          if (recipient == null ||
              !await pendingForwards.hasDelivered(
                phantomId: phantomId,
                senderId: invitation.issuer.id,
                beaconId: beaconId,
                recipientId: recipient,
              )) {
            return null;
          }
          deliveredTo = recipient;
        case InviteCodeStatus.invalid:
        case InviteCodeStatus.blocked:
        case InviteCodeStatus.expired:
          return null;
      }
    }

    BeaconEntity beacon;
    try {
      beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    } on OwnerlessRequest catch (request) {
      return phantomId == null && codeStatus == InviteCodeStatus.available
          ? _RequestOrPostExcerpt(
              InvitePreviewBeacon.lapsedRequest(
                id: beaconId,
                title: request.title,
              ),
            )
          : null;
    } catch (_) {
      return null;
    }
    if (phantomId != null &&
        (beacon.kind != BeaconKind.request ||
            (requestId == null && beacon.status != BeaconStatus.closed))) {
      return null;
    }
    // A signed-in non-recipient can see the closure on a scoped Request link.
    if (deliveredTo != null &&
        callerUserId != null &&
        callerUserId != deliveredTo &&
        (requestId == null || beacon.status != BeaconStatus.closed)) {
      return null;
    }

    final issuerId = invitation.issuer.id;
    Future<bool> issuerCanReadContent() => _guard.canReadContent(
      beaconId: beaconId,
      viewerId: issuerId,
    );

    if (beacon.kind == BeaconKind.request) {
      if (phantomId != null &&
          pendingForwards != null &&
          deliveredTo == null &&
          !pending &&
          (beacon.status != BeaconStatus.closed ||
              !await pendingForwards.hasRequestShare(
                phantomId: phantomId,
                senderId: issuerId,
                beaconId: beaconId,
              ))) {
        return null;
      }
      if (await _requestAuthorBlocksCaller(beacon, issuerId, callerUserId)) {
        return const _BlockedRequestPreview();
      }

      if (deliveredTo != null) {
        if (!await _guard.canReadContent(
          beaconId: beaconId,
          viewerId: deliveredTo,
        )) {
          return null;
        }
        if (beacon.status == BeaconStatus.closed) {
          return _RequestOrPostExcerpt(_lapsedRequest(beacon));
        }
        if (callerUserId == null) return null;
      } else {
        if (codeStatus != InviteCodeStatus.available) return null;
        if (phantomId != null && beacon.status == BeaconStatus.closed) {
          if (!await issuerCanReadContent()) return null;
          if (!pending &&
              !(await _forwardEdgeRepository.fetchDistinctSenderIdsByBeaconId(
                beaconId,
              )).contains(issuerId)) {
            return null;
          }
          return _RequestOrPostExcerpt(_lapsedRequest(beacon));
        }
        final canForward = await BeaconForwardPolicy.canForwardRequestInvite(
          beacon: beacon,
          issuerId: issuerId,
          issuerCanReadContent: issuerCanReadContent,
        );
        if (!canForward ||
            !await hasLiveForwardParentChain(
              invitation.parentForwardEdgeId,
              readEdge: (edgeId) async {
                final edge = await _forwardEdgeRepository.fetchById(edgeId);
                return edge == null
                    ? null
                    : (
                        parentEdgeId: edge.parentEdgeId,
                        active: edge.cancelledAt == null,
                      );
              },
            )) {
          return phantomId == null
              ? _RequestOrPostExcerpt(_lapsedRequest(beacon))
              : null;
        }
      }
      return _RequestOrPostExcerpt(
        InvitePreviewBeacon.visible(
          id: beacon.id,
          kind: beacon.kind,
          title: beacon.title,
          description: beacon.description,
        ),
      );
    }

    final issuerCanRead = await issuerCanReadContent();
    final canPreview = BeaconVisibility.canPreviewInvite(
      BeaconInvitePreviewFacts(
        invitationExists: true,
        invitationConsumed: codeStatus == InviteCodeStatus.consumed,
        invitationExpired: codeStatus == InviteCodeStatus.expired,
        hasBeaconId: true,
        beaconStatus: beacon.status,
        beaconAllowsForward: beacon.allowsForward,
        issuerCanReadContent: issuerCanRead,
        issuerCanForward: beacon.allowsForward && issuerCanRead,
      ),
    );
    if (!canPreview) {
      return null;
    }

    // A Post has no description of its own: its text is the root message.
    final rootId = beacon.postRootMessageId;
    final description = rootId != null
        ? (await _room?.getRoomMessageById(rootId))?.body ?? ''
        : beacon.description;

    return _RequestOrPostExcerpt(
      InvitePreviewBeacon.visible(
        id: beacon.id,
        title: beacon.title,
        description: description,
        kind: beacon.kind,
      ),
    );
  }

  Future<InviteAcceptance> accept({
    required String invitationId,
    required String userId,
    bool reportExpiry = false,
  }) =>
      _accept(invitationId, userId, byCode: false, reportExpiry: reportExpiry);

  /// [previewedLapsed]: the caller was shown the closed-Request dialog; a
  /// Request that reopened since is not accepted without fresh consent.
  Future<InviteAcceptance> acceptAsExisting({
    required String code,
    required String userId,
    bool previewedLapsed = false,
  }) => _accept(code, userId, byCode: true, previewedLapsed: previewedLapsed);

  Future<InviteAcceptance> _accept(
    String invitationId,
    String userId, {
    required bool byCode,
    bool reportExpiry = false,
    bool previewedLapsed = false,
  }) async {
    final invitation = await _invitationRepository.getById(
      invitationId: invitationId,
    );
    if (invitation == null) {
      throw IdNotFoundException(id: invitationId);
    }
    try {
      return await _acceptInvitation(
        invitation,
        userId,
        byCode: byCode,
        reportExpiry: reportExpiry,
        previewedLapsed: previewedLapsed,
      );
    } on IdNotFoundException {
      if (invitation.phantomId != null &&
          await _isBlockedInvite(invitation, userId)) {
        // The locked acceptance check can also lose a race to a new block.
        // Settle the forward after the failed acceptance transaction unwinds.
        await _lapseBlockedInviteForwards(invitation, userId);
      }
      rethrow;
    }
  }

  Future<InviteAcceptance> _acceptInvitation(
    InvitationEntity invitation,
    String userId, {
    required bool byCode,
    required bool reportExpiry,
    required bool previewedLapsed,
  }) async {
    final invitationId = invitation.id;
    await _requireUnblockedInvite(invitation, userId);
    if (invitation.issuer.id == userId) {
      throw const InvitationWrongException(
        description: 'Cannot accept your own invite',
      );
    }
    if (invitation.phantomId != null && invitation.isAccepted) {
      throw const InvitationWrongException.used();
    }
    final isExpired = invitation.isExpiredWithTtl(env.invitationTTL);
    if (isExpired && reportExpiry) {
      throw const InvitationWrongException.expired();
    }
    if (isExpired || (byCode && invitation.isAccepted)) {
      throw IdNotFoundException(id: invitationId);
    }

    final beaconId = invitation.beaconId;
    if (beaconId != null) {
      final kind = await _inviteBeaconKind(beaconId);
      if (kind == BeaconKind.request) {
        return _acceptAndRecord(
          invitation: invitation,
          userId: userId,
          emitInviteAccepted: false,
          mutation: (transaction) => _acceptRequestInvite(
            invitation,
            beaconId,
            userId,
            transaction,
            previewedLapsed: previewedLapsed,
          ),
        );
      }
      return _acceptAndRecord(
        invitation: invitation,
        userId: userId,
        emitInviteAccepted: false,
        mutation: (transaction) => _acceptPostInviteOnly(
          invitation: invitation,
          beaconId: beaconId,
          userId: userId,
          transaction: transaction,
        ),
      );
    }
    final alreadyFriends =
        byCode &&
        await _friendshipLookup.isReciprocalSubscribe(
          viewerId: userId,
          peerId: invitation.issuer.id,
        );
    return _acceptAndRecord(
      invitation: invitation,
      userId: userId,
      emitMutualConnection: !alreadyFriends,
      emitInviteAccepted: !alreadyFriends,
      mutation: (_) async {
        await _lockSenderAndCheckInvite(invitation, userId);
        if (_userRepository case final PlaceholderInviteClaimPort claims
            when invitation.phantomId != null) {
          return claims.claimPlaceholderInvite(
            invitationId: invitationId,
            userId: userId,
          );
        }
        final claimed = await _userRepository.bindMutual(
          invitationId: invitationId,
          userId: userId,
          bindFriendship: !alreadyFriends || invitation.phantomId != null,
        );
        return InviteAcceptance.fromClaim(claimed: claimed);
      },
    );
  }

  Future<BeaconKind> _inviteBeaconKind(String beaconId) async {
    try {
      return (await _beaconRepository.getBeaconById(beaconId: beaconId)).kind;
    } on OwnerlessRequest {
      return BeaconKind.request;
    }
  }

  Future<InviteAcceptance> _acceptRequestInvite(
    InvitationEntity invitation,
    String beaconId,
    String userId,
    AttentionTransaction transaction, {
    required bool previewedLapsed,
  }) async {
    await _lockSenderAndCheckInvite(invitation, userId);
    return _userRepository.acceptRequestInvite(
      invitationId: invitation.id,
      userId: userId,
      previewedLapsed: previewedLapsed,
      onForwardCreated: () async => _recordLinkForward(
        transaction,
        invitation: invitation,
        beacon: await _beaconRepository.getBeaconById(beaconId: beaconId),
        userId: userId,
      ),
    );
  }

  /// Tells [userId] of the forward that accepting a link to [beacon] created.
  Future<void> _recordLinkForward(
    AttentionTransaction transaction, {
    required InvitationEntity invitation,
    required BeaconEntity beacon,
    required String userId,
  }) async => transaction.record(
    await _attentionIntents!.relayReceived(
      beaconId: beacon.id,
      senderId: invitation.issuer.id,
      beaconAuthorId: beacon.author.id,
      recipientIds: [userId],
      beaconKind: beacon.kind,
      sourceEventKey: 'invitation:${invitation.id}:forward',
    ),
  );

  Future<void> _lockSenderAndCheckInvite(
    InvitationEntity invitation,
    String userId,
  ) async {
    if (_userBlockRepository case final UserBlockWriteLocks locks) {
      await locks.lockInviteSender(invitation.issuer.id);
    }
    await _requireUnblockedInvite(invitation, userId);
  }

  Future<void> _requireUnblockedInvite(
    InvitationEntity invitation,
    String userId,
  ) async {
    if (await _isBlockedInvite(invitation, userId)) {
      throw IdNotFoundException(id: invitation.id);
    }
  }

  Future<bool> _isBlockedInvite(InvitationEntity invitation, String userId) =>
      _userBlockRepository.isBlockedPair(a: userId, b: invitation.issuer.id);

  Future<void> _lapseBlockedInviteForwards(
    InvitationEntity invitation,
    String userId, {
    String? requestId,
  }) async {
    final forwards = _pendingForwards;
    final phantomId = invitation.phantomId;
    if (!invitation.isAccepted &&
        _ownerGraph != null &&
        forwards != null &&
        phantomId != null) {
      final ownerId = invitation.issuer.id;
      await _ownerGraph.run({ownerId}, userId, (scope) async {
        if (_userBlockRepository case final UserBlockWriteLocks locks) {
          await locks.lockInviteSender(ownerId);
        }
        if (!await _isBlockedInvite(invitation, userId)) return;
        if (requestId != null &&
            !await forwards.hasPending(
              phantomId: phantomId,
              senderId: ownerId,
              beaconId: requestId,
            )) {
          return;
        }
        await forwards.lapseBlocked(
          scope,
          senderId: ownerId,
          phantomId: phantomId,
          beaconId: requestId,
          unclaimedInviteId: invitation.id,
        );
      });
    }
  }

  Future<InviteAcceptance> _acceptAndRecord({
    required InvitationEntity invitation,
    required String userId,
    required Future<InviteAcceptance> Function(AttentionTransaction transaction)
    mutation,
    bool emitMutualConnection = false,
    bool emitInviteAccepted = true,
  }) async {
    final attention = _attention!;
    Future<InviteAcceptance> acceptInvite() => attention.runAction(
      actorUserId: userId,
      action: (transaction) async {
        final accepted = await mutation(transaction);
        if (accepted == InviteAcceptance.accepted ||
            accepted == InviteAcceptance.connectionDeferred) {
          if (emitInviteAccepted) {
            final accepter = await _userRepository.getById(userId);
            await transaction.record(
              await _attentionIntents!.inviteAccepted(
                notification: InviteAcceptedNotificationIntent(
                  inviterUserId: invitation.issuer.id,
                  accepterUserId: userId,
                  accepterDisplayName: accepter.displayName,
                  actionUrl: '/#/profile/view/$userId',
                  inviteOrigin: 'existing_account',
                  accepterHandle: accepter.handle,
                ),
                sourceEventKey: 'invitation:${invitation.id}:accepted',
              ),
            );
          }
          if (emitMutualConnection && accepted == InviteAcceptance.accepted) {
            await transaction.record(
              await _attentionIntents!.mutualConnectionFormed(
                actorUserId: invitation.issuer.id,
                counterpartUserId: userId,
                sourceEventKey: 'invitation:${invitation.id}:mutual',
              ),
            );
          }
        }
        return accepted == InviteAcceptance.connectionDeferred
            ? InviteAcceptance.accepted
            : accepted;
      },
    );
    final result = await attention.retryOnConflict(acceptInvite);
    if (invitation.phantomId != null && result.isConsumed) {
      await _phantomMergeWake.wake(invitation.id);
    }
    return result;
  }

  Future<InviteAcceptance> _acceptPostInviteOnly({
    required InvitationEntity invitation,
    required String beaconId,
    required String userId,
    required AttentionTransaction transaction,
  }) async {
    if (!await _guard.canReadContent(
      beaconId: beaconId,
      viewerId: invitation.issuer.id,
    )) {
      throw IdNotFoundException(id: invitation.id);
    }
    final beacon = await _lockPostInvite(
      invitation: invitation,
      beaconId: beaconId,
      userId: userId,
    );

    final claimed = await _userRepository.bindMutual(
      invitationId: invitation.id,
      userId: userId,
      bindFriendship: false,
      onForwardCreated: () => _recordLinkForward(
        transaction,
        invitation: invitation,
        beacon: beacon,
        userId: userId,
      ),
    );
    return InviteAcceptance.fromClaim(claimed: claimed);
  }

  Future<bool> delete({
    required String invitationId,
    required String userId,
  }) => _invitationRepository.deleteById(
    invitationId: invitationId,
    userId: userId,
  );
}

sealed class _InviteExcerpt {
  const _InviteExcerpt();
}

final class _BlockedRequestPreview extends _InviteExcerpt {
  const _BlockedRequestPreview();
}

final class _RequestOrPostExcerpt extends _InviteExcerpt {
  const _RequestOrPostExcerpt(this.value);

  final InvitePreviewBeacon value;
}
