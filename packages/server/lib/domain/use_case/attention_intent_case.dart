import 'package:injectable/injectable.dart';
import 'package:tentura_root/consts.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_delivery_direction.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/next_step_mention.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/help_path_node.dart';
import 'beacon_help_offerer_forward_path_case.dart';
import 'package:tentura_server/domain/entity/beacon_notification_context.dart';
import 'package:tentura_server/domain/entity/beacon_notification_intent.dart';
import 'package:tentura_server/domain/entity/invite_accepted_notification_intent.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';
import 'package:tentura_server/domain/entity/notification_recipient_reason.dart';
import 'package:tentura_server/domain/notification/invite_accepted_copy.dart';
import 'package:tentura_server/domain/notification/beacon_notification_copy_builder.dart';
import 'package:tentura_server/domain/notification/beacon_notification_recipient_resolver.dart';
import 'package:tentura_server/domain/notification/notification_excerpt.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/beacon_room_notification_context_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/policy/beacon_hierarchy_notice_copy.dart';

/// Builds the immutable, recipient-specific snapshot recorded by an attention
/// producer. Call this inside the producer's unit of work.
@Singleton(order: 1)
class AttentionIntentCase {
  const AttentionIntentCase(
    this._context,
    this._users,
    this._accessGuard,
    this._userBlocks, {
    this._helpPaths,
  });

  @factoryMethod
  factory AttentionIntentCase.inject(
    BeaconRoomNotificationContextPort context,
    UserRepositoryPort users,
    BeaconAccessGuard accessGuard,
    UserBlockRepositoryPort userBlocks,
    BeaconHelpOffererForwardPathCase helpPaths,
  ) => AttentionIntentCase(
    context,
    users,
    accessGuard,
    userBlocks,
    helpPaths: helpPaths,
  );

  final BeaconHelpOffererForwardPathCase? _helpPaths;

  /// The canonical route selects recipients; each recipient's block mask
  /// determines the names in their own immutable snapshot.
  Future<AttentionDispatchIntent?> forwardHelped({
    required BeaconEntity beacon,
    required String helperId,
  }) async {
    final helpPaths = _helpPaths;
    // Older hand-wired test harnesses omit this collaborator. Production DI
    // uses inject(), which requires it.
    if (helpPaths == null) return null;
    final path = await helpPaths.helpPathFor(
      beaconId: beacon.id,
      helperId: helperId,
    );
    final recipients = <AttentionRecipientSnapshot>[];
    final forwarderIds = {
      for (final node in path)
        if (node.userId case final String id
            when id != beacon.author.id && id != helperId)
          id,
    };
    for (final recipientId in forwarderIds) {
      final hidden = await _userBlocks.hiddenPeerIds(
        viewerId: recipientId,
        peerIds: path.map((node) => node.userId).whereType<String>(),
      );
      final masked = HelpPathNode.collapseAnonymous([
        for (final node in path)
          if (hidden.contains(node.userId))
            const HelpPathNode.anonymous(1)
          else
            node,
      ]);
      recipients.add(
        AttentionRecipientSnapshot(
          recipientId: recipientId,
          reasons: const {AttentionRecipientReason.pathForwarder},
          collapseKey: AttentionCollapseKey.family('forwardHelped', [
            beacon.id,
            recipientId,
          ]),
          role: AttentionRecipientRoleFacts(
            beaconId: beacon.id,
            beaconTitle: beacon.title,
            canReadBeaconContent: await _accessGuard.canReadContent(
              beaconId: beacon.id,
              viewerId: recipientId,
            ),
            forwardHelped: ForwardHelpedDetails(
              authorId: hidden.contains(beacon.author.id)
                  ? null
                  : beacon.author.id,
              helperId: hidden.contains(helperId) ? null : helperId,
              path: masked,
            ),
          ),
        ),
      );
    }
    return AttentionDispatchIntent(
      eventType: AttentionEventType.forwardHelped,
      sourceEventKey: 'forward_helped:${beacon.id}:$helperId',
      actorUserId: null,
      beaconId: beacon.id,
      targetEntityId: helperId,
      kind: NotificationKind.commitmentEvent,
      priority: NotificationPriority.normal,
      title: 'Your forward helped',
      body: 'A helper offered help and was accepted.',
      actionUrl: '/#$kPathBeaconView/${beacon.id}?is_deep_link=true',
      collapseKey: AttentionCollapseKey.family('forwardHelped', [beacon.id]),
      recipients: recipients,
    );
  }

  final BeaconRoomNotificationContextPort _context;
  final UserRepositoryPort _users;
  final BeaconAccessGuard _accessGuard;
  final UserBlockRepositoryPort _userBlocks;

  static const _resolver = BeaconNotificationRecipientResolver();
  static const _copyBuilder = BeaconNotificationCopyBuilder();

  /// [noteForRecipient] — #189 owner decision 1: the forward's note is kept
  /// on each recipient's own receipt too, so the Request's Timeline holds it
  /// and a note row on a For You card is never the note's only copy. A note
  /// is private to its recipient, so it goes onto that recipient's role facts
  /// and nobody else's.
  Future<AttentionDispatchIntent> relayReceived({
    required String beaconId,
    required String senderId,
    required String beaconAuthorId,
    required List<String> recipientIds,
    required String sourceEventKey,
    BeaconKind beaconKind = BeaconKind.request,
    String? Function(String recipientId)? noteForRecipient,
  }) async {
    final intent = await fromBeaconNotification(
      notification: BeaconNotificationIntent(
        kind: NotificationKind.newRelay,
        priority: NotificationPriority.low,
        beaconId: beaconId,
        actorUserId: senderId,
        forwardRecipientIds: recipientIds
            .where((id) => id != senderId && id != beaconAuthorId)
            .toList(),
        beaconKind: beaconKind,
      ),
      eventType: AttentionEventType.relayReceived,
      sourceEventKey: sourceEventKey,
      resolveContext: false,
    );
    if (noteForRecipient == null) return intent;
    return intent.copyWith(
      recipients: [
        for (final recipient in intent.recipients)
          switch (noteForRecipient(recipient.recipientId)?.trim()) {
            final note? when note.isNotEmpty => recipient.copyWith(
              role: recipient.role.copyWith(excerpt: note),
              collapseKey: beaconKind == BeaconKind.post
                  ? AttentionCollapseKey.family('post_shared_note', [
                      beaconId,
                      recipient.recipientId,
                    ])
                  : recipient.collapseKey,
            ),
            _ => recipient,
          },
      ],
    );
  }

  Future<AttentionDispatchIntent> helpOfferSubmitted({
    required String beaconId,
    required String helpOffererId,
    required String authorId,
    required String sourceEventKey,
    List<String> moderatorUserIds = const [],
    bool isBackupOffer = false,
    String message = '',
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.commitmentEvent,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: helpOffererId,
      targetPersonId: authorId,
      moderatorUserIds: moderatorUserIds,
      isBackupOffer: isBackupOffer,
      bodyExcerpt: notificationExcerpt(message),
    ),
    eventType: AttentionEventType.helpOfferSubmitted,
    sourceEventKey: sourceEventKey,
    targetEntityId: helpOffererId,
  );

  /// #516 — the author (and stewards) hear that a helper withdrew: who, why
  /// ([withdrawReason] key and the helper's [note]), whether they were in the
  /// discussion ([leftDiscussion]) and whether the Request's next step
  /// ([nextStep]) still names them, so a plan that relied on them can be
  /// fixed. Recipients are the author and stewards only (never the helper,
  /// never the rest of the room).
  Future<AttentionDispatchIntent> helpWithdrawn({
    required String beaconId,
    required String withdrawerUserId,
    required String sourceEventKey,
    String? withdrawReason,
    String note = '',
    bool leftDiscussion = false,
    String nextStep = '',
  }) async {
    final intent = await fromBeaconNotification(
      notification: BeaconNotificationIntent(
        kind: NotificationKind.commitmentEvent,
        priority: NotificationPriority.normal,
        beaconId: beaconId,
        actorUserId: withdrawerUserId,
        promiseWithdrawn: true,
        bodyExcerpt: notificationExcerpt(note),
      ),
      eventType: AttentionEventType.helpWithdrawn,
      sourceEventKey: sourceEventKey,
      targetEntityId: withdrawerUserId,
    );
    final withdrawer = await _users.getById(withdrawerUserId);
    final mentioned = nextStepMentionsPerson(
      nextStep,
      displayName: withdrawer.displayName,
      handle: withdrawer.handle,
    );
    return intent.copyWith(
      recipients: [
        for (final recipient in intent.recipients)
          recipient.copyWith(
            role: recipient.role.copyWith(
              withdrawReason: (withdrawReason?.isEmpty ?? true)
                  ? null
                  : withdrawReason,
              leftDiscussion: leftDiscussion,
              nextStepMentionsActor: mentioned,
            ),
          ),
      ],
    );
  }

  /// #486 — a recipient answered a forwarded Request with «Can't help». Only
  /// the author hears it, with the recipient's [note]: the reason is said to
  /// the person who has to find someone else, never to the room or to other
  /// helpers.
  Future<AttentionDispatchIntent> forwardDeclined({
    required String beaconId,
    required String declinerUserId,
    required String authorId,
    required String sourceEventKey,
    String note = '',
  }) async {
    final blocked =
        authorId.isEmpty ||
        authorId == declinerUserId ||
        await _userBlocks.isBlockedPair(a: declinerUserId, b: authorId);
    final decliner = await _users.getById(declinerUserId);
    final name = decliner.displayName.trim();
    final excerpt = notificationExcerpt(note);
    final sentence = name.isEmpty ? "Can't help" : "$name can't help";
    return AttentionDispatchIntent(
      eventType: AttentionEventType.forwardDeclined,
      sourceEventKey: sourceEventKey,
      actorUserId: declinerUserId,
      priority: NotificationPriority.normal,
      kind: NotificationKind.commitmentEvent,
      title: name.isEmpty ? "Can't help" : name,
      body: excerpt.isEmpty ? sentence : '$sentence: $excerpt',
      actionUrl:
          '/#$kPathBeaconView/${Uri.encodeQueryComponent(beaconId)}'
          '?is_deep_link=true',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: [
        if (!blocked)
          AttentionRecipientSnapshot(
            recipientId: authorId,
            reasons: const {AttentionRecipientReason.authorOfBeacon},
            role: AttentionRecipientRoleFacts(
              canReadBeaconContent: await _accessGuard.canReadContent(
                beaconId: beaconId,
                viewerId: authorId,
              ),
              beaconId: beaconId,
              targetEntityId: declinerUserId,
              actorUserId: declinerUserId,
              excerpt: excerpt,
            ),
          ),
      ],
      beaconId: beaconId,
      targetEntityId: declinerUserId,
      actorDisplayName: name,
    );
  }

  Future<AttentionDispatchIntent> offerAccepted({
    required String receiverId,
    required String beaconId,
    required String actorUserId,
    required String sourceEventKey,
    String bodyExcerpt = '',
    String beaconTitle = '',
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.roomAccess,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      targetPersonId: receiverId,
      bodyExcerpt: notificationExcerpt(bodyExcerpt),
      beaconTitle: beaconTitle,
    ),
    eventType: AttentionEventType.offerAccepted,
    sourceEventKey: sourceEventKey,
    targetEntityId: receiverId,
  );

  Future<AttentionDispatchIntent> offerDeclined({
    required String receiverId,
    required String beaconId,
    required String actorUserId,
    required String reason,
    required String sourceEventKey,
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.commitmentDeclined,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      targetPersonId: receiverId,
      bodyExcerpt: notificationExcerpt(reason),
    ),
    eventType: AttentionEventType.offerDeclined,
    sourceEventKey: sourceEventKey,
    targetEntityId: receiverId,
  );

  Future<AttentionDispatchIntent> offerRemoved({
    required String receiverId,
    required String beaconId,
    required String actorUserId,
    required String reason,
    required String sourceEventKey,
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.commitmentRemoved,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      targetPersonId: receiverId,
      bodyExcerpt: notificationExcerpt(reason),
    ),
    eventType: AttentionEventType.offerRemoved,
    sourceEventKey: sourceEventKey,
    targetEntityId: receiverId,
  );

  Future<AttentionDispatchIntent> commitmentReleased({
    required String receiverId,
    required String beaconId,
    required String actorUserId,
    required String reason,
    required String sourceEventKey,
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.commitmentReleased,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      targetPersonId: receiverId,
      bodyExcerpt: notificationExcerpt(reason),
    ),
    eventType: AttentionEventType.commitmentReleased,
    sourceEventKey: sourceEventKey,
    targetEntityId: receiverId,
  );

  Future<AttentionDispatchIntent> promiseChanged({
    required String beaconId,
    required String actorUserId,
    required String excerpt,
    required String sourceEventKey,
    String? targetPersonId,
    String? coordinationItemId,
    String beaconTitle = '',
    bool withdrawn = false,
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.promiseMade,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      bodyExcerpt: notificationExcerpt(excerpt),
      targetPersonId: targetPersonId,
      coordinationItemId: coordinationItemId,
      beaconTitle: beaconTitle,
      promiseWithdrawn: withdrawn,
    ),
    eventType: withdrawn
        ? AttentionEventType.promiseWithdrawn
        : AttentionEventType.promiseMade,
    sourceEventKey: sourceEventKey,
  );

  Future<AttentionDispatchIntent> coordinationChanged({
    required String beaconId,
    required String actorUserId,
    required String planExcerpt,
    required String sourceEventKey,
    List<String> admittedUserIds = const [],
    String beaconTitle = '',
  }) => fromBeaconNotification(
    notification: BeaconNotificationIntent(
      kind: NotificationKind.coordinationChanged,
      priority: NotificationPriority.normal,
      beaconId: beaconId,
      actorUserId: actorUserId,
      bodyExcerpt: notificationExcerpt(planExcerpt),
      admittedUserIds: admittedUserIds,
      beaconTitle: beaconTitle,
    ),
    eventType: AttentionEventType.coordinationChanged,
    sourceEventKey: sourceEventKey,
    collapseKey: AttentionCollapseKey.family(
      'coordination_changed',
      [beaconId],
    ),
  );

  /// A deadline event is deliberately directed to the current committed
  /// participants.  Do not derive this from the room context: admission and a
  /// commitment are different facts, and the author must never receive it.
  Future<AttentionDispatchIntent> deadlineChanged({
    required String beaconId,
    required String actorUserId,
    required Set<String> participantUserIds,
    required DateTime? oldEndAt,
    required DateTime? newEndAt,
    required String sourceEventKey,
    DateTime? deadlineDate,
  }) => _deadlineIntent(
    beaconId: beaconId,
    actorUserId: actorUserId,
    participantUserIds: participantUserIds,
    oldEndAt: oldEndAt,
    newEndAt: newEndAt,
    deadlineDate: deadlineDate,
    sourceEventKey: sourceEventKey,
    reminder: false,
  );

  Future<AttentionDispatchIntent> deadlineReminder({
    required String beaconId,
    required Set<String> participantUserIds,
    required DateTime deadline,
    required String sourceEventKey,
    DateTime? deadlineDate,
  }) => _deadlineIntent(
    beaconId: beaconId,
    actorUserId: '',
    participantUserIds: participantUserIds,
    oldEndAt: null,
    newEndAt: deadline,
    deadlineDate: deadlineDate,
    sourceEventKey: sourceEventKey,
    reminder: true,
  );

  Future<AttentionDispatchIntent> _deadlineIntent({
    required String beaconId,
    required String actorUserId,
    required Set<String> participantUserIds,
    required DateTime? oldEndAt,
    required DateTime? newEndAt,
    required DateTime? deadlineDate,
    required String sourceEventKey,
    required bool reminder,
  }) async {
    final oldValue = oldEndAt?.toUtc().toIso8601String() ?? 'none';
    final newValue = newEndAt?.toUtc().toIso8601String() ?? 'none';
    final recipients = participantUserIds
        .where((id) => id.isNotEmpty && id != actorUserId)
        .map(
          (id) => AttentionRecipientSnapshot(
            recipientId: id,
            reasons: const {AttentionRecipientReason.activeParticipant},
            role: AttentionRecipientRoleFacts(
              beaconId: beaconId,
              actorUserId: actorUserId.isEmpty ? null : actorUserId,
              canReadBeaconContent: true,
              newEndAt: newEndAt,
              deadlineDate: deadlineDate,
            ),
          ),
        )
        .toList();
    final deadlineText = newEndAt == null ? 'removed' : newValue;
    return AttentionDispatchIntent(
      eventType: reminder
          ? AttentionEventType.deadlineReminder
          : AttentionEventType.deadlineChanged,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId.isEmpty ? null : actorUserId,
      priority: reminder
          ? NotificationPriority.high
          : NotificationPriority.normal,
      kind: reminder
          ? NotificationKind.deadlineReminder
          : NotificationKind.deadlineChanged,
      title: reminder ? 'Deadline reminder' : 'Deadline changed',
      // The values are immutable occurrence facts as well as user-facing copy.
      body: reminder
          ? 'Deadline: $deadlineText'
          : 'Deadline changed from $oldValue to $deadlineText',
      actionUrl:
          '/#$kPathBeaconView/${Uri.encodeQueryComponent(beaconId)}'
          '?is_deep_link=true',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      beaconId: beaconId,
      recipients: recipients,
    );
  }

  Future<AttentionDispatchIntent> roomMessagePosted({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required Set<String> recipientUserIds,
    required String excerpt,
    required String sourceEventKey,
    String? threadItemId,
    bool questionsScope = false,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: recipientUserIds,
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    threadItemId: threadItemId,
    questionsScope: questionsScope,
    kind: NotificationKind.roomActivityLowPriority,
    // "thread" is an internal word: a Questions message says Questions
    // (#656); General keeps its existing copy.
    emptyTitle: questionsScope
        ? 'New message in Questions'
        : 'New thread message',
    emptyBody: questionsScope
        ? 'New message in Questions'
        : 'New thread message',
  );

  /// The first response of [actorUserId] in a Post room, told to the Post
  /// author ([authorUserId]) once per member.
  Future<AttentionDispatchIntent> postFirstResponse({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String authorUserId,
    required String excerpt,
    required String sourceEventKey,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {authorUserId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.postFirstResponse,
    emptyTitle: 'New response',
    emptyBody: 'replied to your post',
    bodyPrefixedWithActor: true,
    eventType: AttentionEventType.postFirstResponse,
    reason: AttentionRecipientReason.postAuthor,
  );

  /// The warning to a Post's author that it expires soon. Author-only, never
  /// collapsed into another notification.
  Future<AttentionDispatchIntent> postExpiringSoon({
    required String beaconId,
    required String authorUserId,
    DateTime? expiresAt,
  }) async {
    final sourceEventKey = 'post_expiring:$beaconId';
    return AttentionDispatchIntent(
      eventType: AttentionEventType.postExpiringSoon,
      sourceEventKey: sourceEventKey,
      actorUserId: null,
      priority: NotificationPriority.high,
      kind: NotificationKind.postExpiringSoon,
      title: 'Your post is about to expire',
      body: 'Your post expires in under 3 hours',
      actionUrl:
          '/#$kPathPostView/${Uri.encodeQueryComponent(beaconId)}'
          '?is_deep_link=true',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      beaconId: beaconId,
      beaconKind: BeaconKind.post,
      recipients: [
        AttentionRecipientSnapshot(
          recipientId: authorUserId,
          reasons: const {AttentionRecipientReason.postAuthor},
          role: AttentionRecipientRoleFacts(
            beaconId: beaconId,
            canReadBeaconContent: true,
            expiresAt: expiresAt,
          ),
        ),
      ],
    );
  }

  /// Records a Post's new Request for its author in Activity and the digest.
  AttentionDispatchIntent postRequestCreated(BeaconEntity request) {
    final sourceEventKey = 'post_request_created:${request.id}';
    return AttentionDispatchIntent(
      eventType: AttentionEventType.postRequestCreated,
      sourceEventKey: sourceEventKey,
      actorUserId: request.author.id,
      priority: NotificationPriority.low,
      kind: NotificationKind.coordinationChanged,
      title: 'Request created',
      body: request.title,
      actionUrl:
          '/#$kPathBeaconView/${Uri.encodeQueryComponent(request.id)}'
          '?is_deep_link=true',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      beaconId: request.id,
      recipients: [
        AttentionRecipientSnapshot(
          recipientId: request.author.id,
          reasons: const {AttentionRecipientReason.authorOfBeacon},
          role: AttentionRecipientRoleFacts(
            beaconId: request.id,
            beaconTitle: request.title,
            canReadBeaconContent: true,
          ),
          // The digest reads the receipt. This event needs no push job.
          channelEligible: false,
        ),
      ],
    );
  }

  /// «Who'll take it?» (baton) — plan §2.2/B3
  /// (`docs/plans/baton-who-takes-it-plan.md`). All three carry only the
  /// source message's excerpt and never name other candidates (D3/D10).

  /// A candidate is asked to help on [actorUserId]'s baton.
  Future<AttentionDispatchIntent> batonAsked({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String recipientId,
    required String excerpt,
    required String sourceEventKey,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {recipientId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.batonAsked,
    emptyTitle: "Who'll take it?",
    emptyBody: 'asks if you can help',
    bodyPrefixedWithActor: true,
    eventType: AttentionEventType.batonAsked,
    reason: AttentionRecipientReason.batonCandidate,
  );

  /// The taker is told they took [actorUserId]'s baton.
  Future<AttentionDispatchIntent> batonTaken({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String recipientId,
    required String excerpt,
    required String sourceEventKey,
    String? withUserId,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {recipientId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.batonTaken,
    emptyTitle: 'You took it',
    emptyBody: 'You took it',
    titleIsActorName: false,
    eventType: AttentionEventType.batonTaken,
    reason: AttentionRecipientReason.batonTaker,
    withUserId: withUserId,
  );

  /// «Take it on together» (`docs/plans/baton-together-plan.md` §2.6):
  /// [actorUserId] asks [recipientId] to take the baton on with them.
  Future<AttentionDispatchIntent> batonPartnerAsked({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String recipientId,
    required String excerpt,
    required String sourceEventKey,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {recipientId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.batonPartnerAsked,
    emptyTitle: 'Take it on together?',
    emptyBody: 'wants to take it on together with you',
    bodyPrefixedWithActor: true,
    eventType: AttentionEventType.batonPartnerAsked,
    reason: AttentionRecipientReason.batonPartner,
  );

  /// The inviter ([recipientId]) hears whether [actorUserId] joined
  /// ([accepted]) or declined / withdrew.
  Future<AttentionDispatchIntent> batonPartnerAnswered({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String recipientId,
    required String excerpt,
    required String sourceEventKey,
    required bool accepted,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {recipientId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.batonPartnerAnswered,
    emptyTitle: accepted ? 'Together' : "Can't join",
    emptyBody: accepted
        ? 'will take it on with you'
        : "can't join you. Answer again",
    bodyPrefixedWithActor: true,
    eventType: AttentionEventType.batonPartnerAnswered,
    reason: AttentionRecipientReason.batonCandidate,
    accepted: accepted,
  );

  /// The author ([recipientId]) is told everyone answered their baton.
  /// Dispatched once per baton (guarded by `all_answered_notified_at`, B4).
  Future<AttentionDispatchIntent> batonAllAnswered({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required String recipientId,
    required String excerpt,
    required String sourceEventKey,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: {recipientId},
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    kind: NotificationKind.batonAllAnswered,
    emptyTitle: 'Everyone answered',
    emptyBody: "Everyone answered your «Who'll take it?»",
    titleIsActorName: false,
    eventType: AttentionEventType.batonAllAnswered,
    reason: AttentionRecipientReason.batonAuthor,
  );

  /// Post→Request budding (Arch §5.6, plan C2): [inviterUserId] invites
  /// [inviteeUserId] to help on the child Request [beaconId].
  ///
  /// An optional update in Activity, push allowed (like [relayReceived]).
  /// Invitations to one Request share a collapse family, so a burst of them
  /// is one notification. The invite note travels as the excerpt; the receipt
  /// names the invite as its target entity.
  Future<AttentionDispatchIntent> authorInviteReceived({
    required String beaconId,
    required String inviteId,
    required String inviterUserId,
    required String inviteeUserId,
    required String sourceEventKey,
    String note = '',
  }) => _authorInvite(
    eventType: AttentionEventType.authorInviteReceived,
    kind: NotificationKind.authorInviteReceived,
    beaconId: beaconId,
    actorUserId: inviterUserId,
    recipientId: inviteeUserId,
    reason: AttentionRecipientReason.authorInvitee,
    targetEntityId: inviteId,
    sourceEventKey: sourceEventKey,
    collapseKey: AttentionCollapseKey.family(
      AttentionEventType.authorInviteReceived.name,
      [beaconId],
    ),
    channelEligible: true,
    excerpt: note,
  );

  /// The inviter hears that [inviteeUserId] accepted. In-app only.
  Future<AttentionDispatchIntent> authorInviteAccepted({
    required String beaconId,
    required String inviterUserId,
    required String inviteeUserId,
    required String sourceEventKey,
  }) => _authorInvite(
    eventType: AttentionEventType.authorInviteAccepted,
    kind: NotificationKind.authorInviteAccepted,
    beaconId: beaconId,
    actorUserId: inviteeUserId,
    recipientId: inviterUserId,
    reason: AttentionRecipientReason.authorInviter,
    targetEntityId: inviteeUserId,
    sourceEventKey: sourceEventKey,
    collapseKey: AttentionCollapseKey.none(sourceEventKey),
    channelEligible: false,
  );

  /// The inviter hears that [inviteeUserId] declined. In-app only.
  Future<AttentionDispatchIntent> authorInviteDeclined({
    required String beaconId,
    required String inviterUserId,
    required String inviteeUserId,
    required String sourceEventKey,
  }) => _authorInvite(
    eventType: AttentionEventType.authorInviteDeclined,
    kind: NotificationKind.authorInviteDeclined,
    beaconId: beaconId,
    actorUserId: inviteeUserId,
    recipientId: inviterUserId,
    reason: AttentionRecipientReason.authorInviter,
    targetEntityId: inviteeUserId,
    sourceEventKey: sourceEventKey,
    collapseKey: AttentionCollapseKey.none(sourceEventKey),
    channelEligible: false,
  );

  Future<AttentionDispatchIntent> _authorInvite({
    required AttentionEventType eventType,
    required NotificationKind kind,
    required String beaconId,
    required String actorUserId,
    required String recipientId,
    required AttentionRecipientReason reason,
    required String targetEntityId,
    required String sourceEventKey,
    required String collapseKey,
    required bool channelEligible,
    String excerpt = '',
  }) async {
    final blocked =
        recipientId.isEmpty ||
        recipientId == actorUserId ||
        await _userBlocks.isBlockedPair(a: actorUserId, b: recipientId);
    final actor = await _users.getById(actorUserId);
    final copy = _copyBuilder.build(
      intent: BeaconNotificationIntent(
        kind: kind,
        priority: NotificationPriority.normal,
        beaconId: beaconId,
        actorUserId: actorUserId,
        bodyExcerpt: notificationExcerpt(excerpt),
      ),
      actorDisplayName: actor.displayName,
    );
    return AttentionDispatchIntent(
      eventType: eventType,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      priority: NotificationPriority.normal,
      kind: kind,
      title: copy.title,
      body: copy.body,
      actionUrl: copy.actionUrl,
      actorDisplayName: actor.displayName,
      collapseKey: collapseKey,
      recipients: [
        if (!blocked)
          AttentionRecipientSnapshot(
            recipientId: recipientId,
            reasons: {reason},
            role: AttentionRecipientRoleFacts(
              canReadBeaconContent: await _accessGuard.canReadContent(
                beaconId: beaconId,
                viewerId: recipientId,
              ),
              beaconId: beaconId,
              targetEntityId: targetEntityId,
              actorUserId: actorUserId,
              excerpt: copy.excerpt.isEmpty ? null : copy.excerpt,
            ),
            channelEligible: channelEligible,
          ),
      ],
      beaconId: beaconId,
      targetEntityId: targetEntityId,
    );
  }

  /// Request plan («либретто», #220) — `plan-implementation.md` §4.6.
  ///
  /// One builder for every plan event: the caller has already resolved who
  /// hears it and why ([recipients]). [stepTitle] is the only user text the
  /// copy carries; times appear only as [relativeMinutes] (plan K16).
  /// [collapseFamily] makes each recipient's push and email coalesce per
  /// Request (`<family>:<beaconId>:<recipientId>`).
  Future<AttentionDispatchIntent> planEvent({
    required AttentionEventType eventType,
    required String beaconId,
    required String beaconTitle,
    required String? actorUserId,
    required Map<String, AttentionRecipientReason> recipients,
    required String sourceEventKey,
    String? stepId,
    String stepTitle = '',
    int? relativeMinutes,
    bool channelEligible = true,
    String? collapseFamily,
  }) async {
    final kind = _planKind(eventType);
    final actor = actorUserId == null || actorUserId.isEmpty
        ? null
        : actorUserId;
    final candidateIds = [
      for (final id in recipients.keys)
        if (id.isNotEmpty && id != actor) id,
    ];
    final hidden = actor == null
        ? const <String>{}
        : await _userBlocks.hiddenPeerIds(
            viewerId: actor,
            peerIds: candidateIds,
          );
    final snapshots = <AttentionRecipientSnapshot>[];
    for (final id in candidateIds) {
      if (hidden.contains(id)) continue;
      snapshots.add(
        AttentionRecipientSnapshot(
          recipientId: id,
          reasons: {recipients[id]!},
          collapseKey: collapseFamily == null
              ? null
              : AttentionCollapseKey.family(collapseFamily, [beaconId, id]),
          channelEligible: channelEligible,
          role: AttentionRecipientRoleFacts(
            canReadBeaconContent: await _accessGuard.canReadContent(
              beaconId: beaconId,
              viewerId: id,
            ),
            beaconId: beaconId,
            coordinationItemId: stepId,
            actorUserId: actor,
            beaconTitle: beaconTitle.trim().isEmpty ? null : beaconTitle.trim(),
            excerpt: stepTitle,
            relativeMinutes: relativeMinutes,
          ),
        ),
      );
    }
    final actorName = actor == null
        ? ''
        : (await _users.getById(actor)).displayName.trim();
    final notification = BeaconNotificationIntent(
      kind: kind,
      priority: switch (eventType) {
        AttentionEventType.planEdited ||
        AttentionEventType.planStepDone => NotificationPriority.low,
        _ => NotificationPriority.normal,
      },
      beaconId: beaconId,
      actorUserId: actor ?? '',
      bodyExcerpt: notificationExcerpt(stepTitle),
      beaconTitle: beaconTitle,
      coordinationItemId: stepId,
      relativeMinutes: relativeMinutes,
    );
    final copy = _copyBuilder.build(
      intent: notification,
      actorDisplayName: actorName,
    );
    return AttentionDispatchIntent(
      eventType: eventType,
      sourceEventKey: sourceEventKey,
      actorUserId: actor,
      priority: notification.priority,
      kind: kind,
      title: copy.title,
      body: copy.body,
      actionUrl: copy.actionUrl,
      actorDisplayName: actorName,
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: snapshots,
      beaconId: beaconId,
      coordinationItemId: stepId,
    );
  }

  static NotificationKind _planKind(
    AttentionEventType eventType,
  ) => switch (eventType) {
    AttentionEventType.planStepDue => NotificationKind.planStepDue,
    AttentionEventType.planStepTurn => NotificationKind.planStepTurn,
    AttentionEventType.planChangePending => NotificationKind.planChangePending,
    AttentionEventType.planStepReminder => NotificationKind.planStepReminder,
    AttentionEventType.planStepOverdue => NotificationKind.planStepOverdue,
    AttentionEventType.planStepLate => NotificationKind.planStepLate,
    AttentionEventType.planCantMake => NotificationKind.planCantMake,
    AttentionEventType.planStepUnassigned =>
      NotificationKind.planStepUnassigned,
    AttentionEventType.planEdited => NotificationKind.planEdited,
    AttentionEventType.planStepDone => NotificationKind.planStepDone,
    _ => throw ArgumentError.value(
      eventType,
      'eventType',
      'not a Request plan event',
    ),
  };

  /// Personal `@handle` mention — same Updates event as [roomMessagePosted],
  /// but [NotificationKind.roomMention] (coordination) for push/email.
  Future<AttentionDispatchIntent> roomMentioned({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required Set<String> recipientUserIds,
    required String excerpt,
    required String sourceEventKey,
    String? threadItemId,
    bool questionsScope = false,
  }) => _directedRoomMessage(
    beaconId: beaconId,
    messageId: messageId,
    actorUserId: actorUserId,
    recipientUserIds: recipientUserIds,
    excerpt: excerpt,
    sourceEventKey: sourceEventKey,
    threadItemId: threadItemId,
    questionsScope: questionsScope,
    kind: NotificationKind.roomMention,
    emptyTitle: 'New mention',
    emptyBody: questionsScope ? 'mentioned you in Questions' : 'mentioned you',
    bodyPrefixedWithActor: true,
  );

  // DORMANT(item-threads): threadItemId scopes attention deep links; the only live thread scope is Request Questions (kind 7, [questionsScope]), which deep-links to its own screen.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<AttentionDispatchIntent> _directedRoomMessage({
    required String beaconId,
    required String messageId,
    required String actorUserId,
    required Set<String> recipientUserIds,
    required String excerpt,
    required String sourceEventKey,
    required NotificationKind kind,
    required String emptyTitle,
    required String emptyBody,
    String? threadItemId,
    bool questionsScope = false,
    bool titleIsActorName = true,
    bool bodyPrefixedWithActor = false,
    AttentionEventType eventType = AttentionEventType.roomMessagePosted,
    AttentionRecipientReason reason =
        AttentionRecipientReason.directedChatTarget,
    bool? accepted,
    String? withUserId,
  }) async {
    final actor = await _users.getById(actorUserId);
    final actorName = actor.displayName.trim();
    final candidateIds = recipientUserIds
        .where((id) => id.isNotEmpty && id != actorUserId)
        .toList();
    final hiddenPeerIds = await _userBlocks.hiddenPeerIds(
      viewerId: actorUserId,
      peerIds: candidateIds,
    );
    final recipients = <AttentionRecipientSnapshot>[];
    for (final recipientId in candidateIds) {
      if (hiddenPeerIds.contains(recipientId)) continue;
      recipients.add(
        AttentionRecipientSnapshot(
          recipientId: recipientId,
          reasons: {reason},
          role: AttentionRecipientRoleFacts(
            canReadBeaconContent: await _accessGuard.canReadContent(
              beaconId: beaconId,
              viewerId: recipientId,
            ),
            beaconId: beaconId,
            coordinationItemId: threadItemId,
            messageId: messageId,
            actorUserId: actorUserId,
            excerpt:
                (eventType == AttentionEventType.roomMessagePosted &&
                        !questionsScope) ||
                    eventType == AttentionEventType.postFirstResponse ||
                    eventType == AttentionEventType.batonAsked ||
                    eventType == AttentionEventType.batonTaken ||
                    eventType == AttentionEventType.batonAllAnswered ||
                    eventType == AttentionEventType.batonPartnerAsked ||
                    eventType == AttentionEventType.batonPartnerAnswered
                ? excerpt
                : null,
            accepted: accepted,
            withUserId: withUserId,
          ),
        ),
      );
    }
    final encodedBeacon = Uri.encodeQueryComponent(beaconId);
    final encodedMessage = Uri.encodeQueryComponent(messageId);
    final encodedThread = Uri.encodeQueryComponent(
      threadItemId != null && threadItemId.isNotEmpty
          ? threadItemId
          : 'general',
    );
    // Request Questions: notifications never store or push the message
    // text (receipts outlive a later ban or block); the screen shows it
    // through the policy-gated API.
    final safeExcerpt = questionsScope ? '' : notificationExcerpt(excerpt);
    final title = titleIsActorName && actorName.isNotEmpty
        ? actorName
        : emptyTitle;
    final body = safeExcerpt.isNotEmpty
        ? safeExcerpt
        : (bodyPrefixedWithActor && actorName.isNotEmpty
              ? '$actorName $emptyBody'
              : emptyBody);
    final beaconKind = await _context.loadBeaconKind(beaconId);
    final detailPath = switch (beaconKind) {
      BeaconKind.post => kPathPostView,
      BeaconKind.request => kPathBeaconView,
    };
    return AttentionDispatchIntent(
      eventType: eventType,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      priority: NotificationPriority.normal,
      kind: kind,
      title: title,
      body: body,
      // A Request Questions message opens the Questions screen, not
      // General.
      actionUrl: questionsScope
          ? '/#$kPathBeaconQuestions/$encodedBeacon'
          : '/#$detailPath/$encodedBeacon?tab=threads&thread=$encodedThread'
                '&entry=deep_link&is_deep_link=true&message=$encodedMessage',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: recipients,
      beaconId: beaconId,
      coordinationItemId: threadItemId,
      messageId: messageId,
      beaconKind: beaconKind,
      actorDisplayName: actorName,
    );
  }

  Future<AttentionDispatchIntent> requestStatusChanged({
    required String beaconId,
    required String fromStatus,
    required String toStatus,
    required String sourceEventKey,
    String? actorUserId,
  }) async {
    final context = await _context.loadContextForBeacon(beaconId);
    final reasonsByRecipient = await _statusChangeAudience(
      context,
      actorUserId: actorUserId,
    );

    final recipients = <AttentionRecipientSnapshot>[];
    for (final entry in reasonsByRecipient.entries) {
      final watcherOnly =
          entry.value.length == 1 &&
          entry.value.contains(AttentionRecipientReason.inboxStanceHolder);
      recipients.add(
        AttentionRecipientSnapshot(
          recipientId: entry.key,
          reasons: entry.value,
          collapseKey: watcherOnly
              ? AttentionCollapseKey.family('request_status', [beaconId])
              : null,
          channelEligible: !watcherOnly,
          role: AttentionRecipientRoleFacts(
            canReadBeaconContent: await _accessGuard.canReadContent(
              beaconId: beaconId,
              viewerId: entry.key,
            ),
            beaconId: beaconId,
            actorUserId: actorUserId,
            toStatus: toStatus,
            fromStatus: fromStatus,
          ),
        ),
      );
    }

    final actorName = actorUserId == null
        ? null
        : (await _users.getById(actorUserId)).displayName.trim();
    final transition = '$fromStatus to $toStatus';
    return AttentionDispatchIntent(
      eventType: AttentionEventType.requestStatusChanged,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      priority: NotificationPriority.low,
      kind: NotificationKind.roomActivityLowPriority,
      title: 'Request status changed',
      body: actorName == null || actorName.isEmpty
          ? 'Request moved from $transition'
          : '$actorName moved the request from $transition',
      actionUrl:
          '/#$kPathBeaconView/${Uri.encodeQueryComponent(beaconId)}'
          '?is_deep_link=true',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: recipients,
      beaconId: beaconId,
      actorDisplayName: actorName,
    );
  }

  Future<AttentionDispatchIntent> beaconHierarchyStatusChanged({
    required String destinationBeaconId,
    required String messageId,
    required BeaconHierarchyDeliveryDirection direction,
    required BeaconStatus toStatus,
    required DateTime occurredAt,
    required String sourceEventKey,
    required bool sourceDeleted,
    String? relatedBeaconId,
    String? actorUserId,
  }) async {
    final context = await _context.loadContextForBeacon(destinationBeaconId);
    final reasonsByRecipient = await _statusChangeAudience(
      context,
      actorUserId: actorUserId,
    );

    final recipients = <AttentionRecipientSnapshot>[];
    for (final entry in reasonsByRecipient.entries) {
      final watcherOnly =
          entry.value.length == 1 &&
          entry.value.contains(AttentionRecipientReason.inboxStanceHolder);
      recipients.add(
        AttentionRecipientSnapshot(
          recipientId: entry.key,
          reasons: entry.value,
          collapseKey: watcherOnly
              ? AttentionCollapseKey.family(
                  'request_status',
                  [destinationBeaconId],
                )
              : null,
          channelEligible: !watcherOnly,
          role: AttentionRecipientRoleFacts(
            canReadBeaconContent: await _accessGuard.canReadContent(
              beaconId: destinationBeaconId,
              viewerId: entry.key,
            ),
            beaconId: destinationBeaconId,
            messageId: messageId,
            actorUserId: actorUserId,
            toStatus: toStatus.name,
            relatedBeaconId: relatedBeaconId,
            direction: direction.name,
          ),
        ),
      );
    }

    final encodedBeacon = Uri.encodeQueryComponent(destinationBeaconId);
    final encodedMessage = Uri.encodeQueryComponent(messageId);
    return AttentionDispatchIntent(
      eventType: AttentionEventType.beaconHierarchyStatusChanged,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      priority: NotificationPriority.low,
      kind: NotificationKind.roomActivityLowPriority,
      title: BeaconHierarchyNoticeCopy.attentionTitle(direction: direction),
      body: BeaconHierarchyNoticeCopy.attentionBody(
        direction: direction,
        toStatus: toStatus,
        occurredAt: occurredAt,
        sourceDeleted: sourceDeleted,
      ),
      actionUrl:
          '/#$kPathBeaconView/$encodedBeacon?tab=threads&thread=general'
          '&entry=deep_link&is_deep_link=true&message=$encodedMessage',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: recipients,
      beaconId: destinationBeaconId,
      messageId: messageId,
    );
  }

  /// Status-change audience shared by [requestStatusChanged] and
  /// [beaconHierarchyStatusChanged]: author, stewards, admitted members,
  /// active participants and inbox stance holders, in that insertion order,
  /// skipping empty ids and the actor, minus peers hidden from the actor.
  Future<Map<String, Set<AttentionRecipientReason>>> _statusChangeAudience(
    BeaconNotificationContext context, {
    required String? actorUserId,
  }) async {
    final reasonsByRecipient = <String, Set<AttentionRecipientReason>>{};

    void addReasons(
      Iterable<String> userIds,
      AttentionRecipientReason reason,
    ) {
      for (final userId in userIds) {
        if (userId.isEmpty || userId == actorUserId) continue;
        reasonsByRecipient.putIfAbsent(userId, () => {}).add(reason);
      }
    }

    addReasons(
      [context.beaconAuthorId],
      AttentionRecipientReason.authorOfBeacon,
    );
    addReasons(
      context.stewardUserIds,
      AttentionRecipientReason.roomModeratorOrSteward,
    );
    addReasons(
      context.admittedUserIds,
      AttentionRecipientReason.admittedRoomMember,
    );
    addReasons(
      context.activeHelpOfferUserIds,
      AttentionRecipientReason.activeParticipant,
    );
    addReasons(
      context.activeRequestParticipantUserIds,
      AttentionRecipientReason.activeParticipant,
    );
    addReasons(
      context.activePlanParticipantUserIds,
      AttentionRecipientReason.activeParticipant,
    );
    addReasons(
      context.inboxStanceUserIds,
      AttentionRecipientReason.inboxStanceHolder,
    );

    if (actorUserId != null) {
      final hiddenPeerIds = await _userBlocks.hiddenPeerIds(
        viewerId: actorUserId,
        peerIds: reasonsByRecipient.keys,
      );
      hiddenPeerIds.forEach(reasonsByRecipient.remove);
    }

    return reasonsByRecipient;
  }

  Future<AttentionDispatchIntent> mutualConnectionFormed({
    required String actorUserId,
    required String counterpartUserId,
    required String sourceEventKey,
    String? lapsedRequestTitle,
  }) async {
    final actor = await _users.getById(actorUserId);
    final actorName = actor.displayName.trim();
    final blocked = await _userBlocks.isBlockedPair(
      a: actorUserId,
      b: counterpartUserId,
    );
    return AttentionDispatchIntent(
      eventType: AttentionEventType.mutualConnectionFormed,
      sourceEventKey: sourceEventKey,
      actorUserId: actorUserId,
      priority: NotificationPriority.normal,
      kind: NotificationKind.inviteAccepted,
      title: InviteAcceptedCopy.mutualConnectionTitle(),
      body: InviteAcceptedCopy.mutualConnectionBody(
        actorDisplayName: actorName,
        lapsedRequestTitle: lapsedRequestTitle,
      ),
      actionUrl: '/#/profile/view/${Uri.encodeQueryComponent(actorUserId)}',
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: blocked
          ? const []
          : [
              AttentionRecipientSnapshot(
                recipientId: counterpartUserId,
                reasons: const {AttentionRecipientReason.reciprocalCounterpart},
                role: AttentionRecipientRoleFacts(
                  targetEntityId: actorUserId,
                  actorUserId: actorUserId,
                  lapsedRequestTitle: lapsedRequestTitle,
                ),
              ),
            ],
      targetEntityId: actorUserId,
      actorDisplayName: actorName,
    );
  }

  Future<AttentionDispatchIntent> fromBeaconNotification({
    required BeaconNotificationIntent notification,
    required AttentionEventType eventType,
    required String sourceEventKey,
    String? collapseKey,
    String? targetEntityId,
    bool resolveContext = true,
  }) async {
    final context = resolveContext
        ? await _context.loadContextForBeacon(notification.beaconId)
        : const BeaconNotificationContext();
    final resolvedRecipients = _resolver.resolveRecipients(
      intent: notification,
      ctx: context,
    );
    final hiddenPeerIds = await _userBlocks.hiddenPeerIds(
      viewerId: notification.actorUserId,
      peerIds: resolvedRecipients.map((recipient) => recipient.userId),
    );
    final recipients = resolvedRecipients
        .where((recipient) => !hiddenPeerIds.contains(recipient.userId))
        .toList();
    final readers = notification.beaconId.isEmpty
        ? const <String>{}
        : await _accessGuard.readableContentViewerIds(
            beaconId: notification.beaconId,
            viewerIds: recipients.map((recipient) => recipient.userId),
          );
    final actor = await _users.getById(notification.actorUserId);
    final copy = _copyBuilder.build(
      intent: notification,
      actorDisplayName: actor.displayName,
    );

    return AttentionDispatchIntent(
      eventType: eventType,
      sourceEventKey: sourceEventKey,
      actorUserId: notification.actorUserId,
      priority: notification.priority,
      kind: notification.kind,
      title: copy.title,
      body: copy.body,
      actionUrl: copy.actionUrl,
      actorDisplayName: actor.displayName,
      collapseKey: collapseKey ?? AttentionCollapseKey.none(sourceEventKey),
      recipients: [
        for (final recipient in recipients)
          AttentionRecipientSnapshot(
            recipientId: recipient.userId,
            reasons: recipient.reasons.map(_attentionReason).toSet(),
            role: AttentionRecipientRoleFacts(
              canReadBeaconContent: readers.contains(recipient.userId),
              beaconId: notification.beaconId.isEmpty
                  ? null
                  : notification.beaconId,
              coordinationItemId: notification.coordinationItemId,
              targetEntityId: targetEntityId ?? notification.targetPersonId,
              actorUserId: notification.actorUserId,
              beaconTitle: notification.beaconTitle.trim().isEmpty
                  ? null
                  : notification.beaconTitle.trim(),
              excerpt: copy.excerpt,
              isBackupOffer: eventType == AttentionEventType.helpOfferSubmitted
                  ? notification.isBackupOffer
                  : null,
            ),
          ),
      ],
      beaconId: notification.beaconId.isEmpty ? null : notification.beaconId,
      coordinationItemId: notification.coordinationItemId,
      targetEntityId: targetEntityId ?? notification.targetPersonId,
      beaconKind: notification.beaconKind,
    );
  }

  Future<AttentionDispatchIntent> inviteAccepted({
    required InviteAcceptedNotificationIntent notification,
    required String sourceEventKey,
    String? lapsedRequestTitle,
  }) async {
    final accepterName = notification.accepterDisplayName.trim();
    final handle = notification.accepterHandle.trim();
    final titleParts = <String>[
      if (accepterName.isNotEmpty) accepterName,
      if (handle.isNotEmpty) '@$handle',
    ];
    final title = titleParts.isEmpty
        ? 'Invitation accepted'
        : titleParts.join(' · ');
    final body = switch (notification.inviteOrigin) {
      'new_account' => InviteAcceptedCopy.newAccount.en,
      'existing_account' => InviteAcceptedCopy.existingAccount.en,
      _ => InviteAcceptedCopy.connected.en,
    };
    final blocked = await _userBlocks.isBlockedPair(
      a: notification.accepterUserId,
      b: notification.inviterUserId,
    );
    return AttentionDispatchIntent(
      eventType: AttentionEventType.inviteAccepted,
      sourceEventKey: sourceEventKey,
      actorUserId: notification.accepterUserId,
      priority: NotificationPriority.normal,
      kind: NotificationKind.inviteAccepted,
      title: title,
      body: InviteAcceptedCopy.withLapsedRequest(body, lapsedRequestTitle),
      actionUrl: notification.actionUrl,
      collapseKey: AttentionCollapseKey.none(sourceEventKey),
      recipients: blocked
          ? const []
          : [
              AttentionRecipientSnapshot(
                recipientId: notification.inviterUserId,
                reasons: const {AttentionRecipientReason.inviter},
                role: AttentionRecipientRoleFacts(
                  targetEntityId: notification.accepterUserId,
                  actorUserId: notification.accepterUserId,
                  inviteOrigin: notification.inviteOrigin,
                  lapsedRequestTitle: lapsedRequestTitle,
                ),
              ),
            ],
      targetEntityId: notification.accepterUserId,
      actorDisplayName: accepterName,
    );
  }

  AttentionRecipientReason _attentionReason(
    NotificationRecipientReason reason,
  ) => switch (reason) {
    NotificationRecipientReason.targetOfAsk =>
      AttentionRecipientReason.targetOfAsk,
    NotificationRecipientReason.authorOfBeacon =>
      AttentionRecipientReason.authorOfBeacon,
    NotificationRecipientReason.activeParticipant =>
      AttentionRecipientReason.activeParticipant,
    NotificationRecipientReason.affectedParticipant =>
      AttentionRecipientReason.affectedParticipant,
    NotificationRecipientReason.roomModeratorOrSteward =>
      AttentionRecipientReason.roomModeratorOrSteward,
    NotificationRecipientReason.admittedRoomMember =>
      AttentionRecipientReason.admittedRoomMember,
    NotificationRecipientReason.forwardRecipient =>
      AttentionRecipientReason.forwardRecipient,
  };
}
