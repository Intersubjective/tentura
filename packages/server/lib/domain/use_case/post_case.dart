import 'dart:typed_data';

import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/post_draft_attachment.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/entity/post_summary.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_creation_policy.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';

import 'beacon_case.dart';
import 'beacon_room_case.dart';
import 'forward_case.dart';
import 'phantom_case.dart';
import 'post_close_operation.dart';
import 'transactional_attention_case.dart';

/// Post-specific flows that compose the Request use cases.
// Order 3: depends on `BeaconRoomCase` (order 3).
@Singleton(order: 3)
class PostCase {
  @FactoryMethod(preResolve: true)
  static Future<PostCase> createInstance(
    ForwardCase forwardCase,
    BeaconRoomCase roomCase,
    BeaconRepositoryPort beaconRepository,
    PostLockPort postLock,
    TransactionalAttentionCase attention,
  ) async => PostCase(
    forwardCase: forwardCase,
    roomCase: roomCase,
    beaconRepository: beaconRepository,
    postLock: postLock,
    attention: attention,
  );

  PostCase({
    required this._forwardCase,
    required this._roomCase,
    required this._beaconRepository,
    required this._postLock,
    required this._attention,
    this._phantomCase,
    BeaconCase? beaconCase,
  }) : _injectedBeaconCase = beaconCase,
       _agentSend = null;

  /// Bind attribution to one publication, never to the shared case. The app
  /// and agent then use the same lock, recovery and delivery path.
  PostCase.forAgentPublication(
    PostCase source, {
    required String grantId,
    required String clientMessageId,
    required Set<String> attachmentIds,
  }) : _injectedBeaconCase = source._injectedBeaconCase,
       _phantomCase = source._phantomCase,
       _forwardCase = source._forwardCase,
       _roomCase = source._roomCase,
       _beaconRepository = source._beaconRepository,
       _postLock = source._postLock,
       _attention = source._attention,
       _agentSend = (
         grantId: grantId,
         clientMessageId: clientMessageId,
         attachmentIds: attachmentIds,
       );

  /// `attachmentIds` are the draft attachments the approved call covers.
  final ({String grantId, String clientMessageId, Set<String> attachmentIds})?
  _agentSend;

  /// Open Post conversations; the client chooses their ordering.
  Future<List<PostSummary>> myPosts(String viewerId) =>
      _beaconRepository.myPosts(viewerId);

  /// One row of [myPosts], for the Post screen.
  Future<PostSummary?> postSummary({
    required String viewerId,
    required String beaconId,
  }) => _beaconRepository.postSummary(viewerId: viewerId, beaconId: beaconId);

  final BeaconCase? _injectedBeaconCase;

  /// Resolved lazily: `BeaconCase` is pre-resolved by DI after this case.
  BeaconCase get _beaconCase => _injectedBeaconCase ?? GetIt.I<BeaconCase>();
  final PhantomCase? _phantomCase;
  final ForwardCase _forwardCase;
  final BeaconRoomCase _roomCase;
  final BeaconRepositoryPort _beaconRepository;
  final PostLockPort _postLock;
  final TransactionalAttentionCase _attention;

  /// Commits the draft's status before delivering to [recipientIds] and posting
  /// the root message in a transaction without the hierarchy lock. The root
  /// message takes the attachments saved on the draft, which nothing uploads
  /// again. [lifetimeHours] (1…72, default 72) sets when the Post expires. An
  /// open Post without a root retries delivery alone; after success the
  /// author gets the existing ids and current pending invitation codes.
  /// [phantomRecipientIds] are queued for registration, never admitted here.
  Future<PostPublishResult> publish({
    required String authorId,
    required String beaconId,
    required String body,
    required List<String> mentionUserIds,
    required List<int> mentionOffsets,
    required List<int> mentionLengths,
    required List<String> recipientIds,
    required Map<String, String> notes,
    List<String> phantomRecipientIds = const [],
    BeaconForwardPolicyValue? forwardPolicy,
    int? lifetimeHours,
  }) async {
    final agentSend = _agentSend;
    final post = await postForPublication(
      authorId: authorId,
      beaconId: beaconId,
    );
    final existing = await _publishedResult(post);
    if (existing != null) return existing;
    if (lifetimeHours != null &&
        (lifetimeHours < BeaconPostLifetime.minHours ||
            lifetimeHours > BeaconPostLifetime.maxHours)) {
      throw const PostLifetimeInvalidException();
    }
    // Refuse oversized text before either publication transaction can write.
    final text = BeaconCreationPolicy.normalizeStandaloneDescription(
      body,
      kind: BeaconKind.post,
    );
    final phantoms = phantomRecipientIds.isEmpty
        ? null
        : _phantomCase ?? GetIt.I<PhantomCase>();
    // The owner transaction must be outermost and end at each phase boundary.
    Future<T> runPhase<T>({required Future<T> Function() action}) =>
        phantoms == null
        ? _attention.runAction(actorUserId: authorId, action: (_) => action())
        : phantoms.withPostRecipientScope(authorId, (_) => action());

    final stampedInThisCall = post.status == BeaconStatus.draft;
    if (stampedInThisCall) {
      await runPhase<void>(
        action: () async {
          await _postLock.lockForPostMutation(beaconId);
          final current = await postForPublication(
            authorId: authorId,
            beaconId: beaconId,
          );
          if (current.status != BeaconStatus.draft) return;
          await _publicationAttachments(beaconId, text);
          final resolvedForward = forwardPolicy ?? current.forwardPolicy;
          final draftLifetimeHours =
              lifetimeHours ??
              await _beaconRepository.postDraftLifetimeHours(beaconId);
          if (draftLifetimeHours != null &&
              (draftLifetimeHours < BeaconPostLifetime.minHours ||
                  draftLifetimeHours > BeaconPostLifetime.maxHours)) {
            throw const PostLifetimeInvalidException();
          }
          await _beaconRepository.setForwardPolicy(
            beaconId: beaconId,
            policy: resolvedForward,
          );
          await _beaconCase.publishDraft(userId: authorId, beaconId: beaconId);
          // `publishDraft` stamps the 72 h default; a shorter choice restamps.
          if (draftLifetimeHours != null &&
              draftLifetimeHours != BeaconPostLifetime.maxHours) {
            await _beaconRepository.setPostLifetime(
              beaconId: beaconId,
              lifetime: Duration(hours: draftLifetimeHours),
            );
          }
          // A refused recipient fails the call before the status commits.
          if (recipientIds.isNotEmpty) {
            await _forwardCase.checkPostForward(
              senderId: authorId,
              beaconId: beaconId,
              recipientIds: recipientIds,
            );
          }
          await phantoms?.preparePostRecipients(
            ownerId: authorId,
            beaconId: beaconId,
            ids: phantomRecipientIds,
            notes: notes,
            checkOnly: true,
          );
        },
      );
    }
    return runPhase(
      action: () async {
        await _postLock.lockForPostDelivery(beaconId, senderId: authorId);
        final current = await postForPublication(
          authorId: authorId,
          beaconId: beaconId,
        );
        final existing = await _publishedResult(current);
        if (existing != null) return existing;
        if (current.status != BeaconStatus.open) {
          throw const PostNotOpenException();
        }
        // Recovery autosaves can change the lifetime after the status commits.
        // A retry re-reads it under the delivery lock; a call that just
        // stamped the lifetime itself (phase 1) keeps what it stamped.
        if (!stampedInThisCall) {
          final savedLifetimeHours = await _beaconRepository
              .postDraftLifetimeHours(beaconId);
          if (savedLifetimeHours != null) {
            await _beaconRepository.setPostLifetime(
              beaconId: beaconId,
              lifetime: Duration(hours: savedLifetimeHours),
            );
          }
        }
        final codes = await phantoms?.preparePostRecipients(
          ownerId: authorId,
          beaconId: beaconId,
          ids: phantomRecipientIds,
          notes: notes,
        );
        // Without recipients the Post stays visible only to its author —
        // `beacon_can_read_content` already admits the author unconditionally.
        if (recipientIds.isNotEmpty) {
          await _forwardCase.forward(
            senderId: authorId,
            beaconId: beaconId,
            recipientIds: recipientIds,
            perRecipientNotes: notes,
          );
        }
        // Read under the Post lock: an addition either committed before
        // this point and moves now, or sees a published Post and is refused.
        final saved = await _publicationAttachments(beaconId, text);
        final String rootMessageId;
        if (agentSend != null) {
          // The approval covers exactly these files; another session may have
          // changed the draft since.
          if (saved.length != agentSend.attachmentIds.length ||
              !saved.every((r) => agentSend.attachmentIds.contains(r.id))) {
            throw const PostDraftChangedException();
          }
          rootMessageId = await _roomCase.createAgentMessage(
            beaconId: beaconId,
            userId: authorId,
            body: text,
            scope: RoomHistoryScope.discussion,
            grantId: agentSend.grantId,
            clientMessageId: agentSend.clientMessageId,
            savedAttachments: [for (final row in saved) row.upload],
          );
        } else {
          final message = await _roomCase.createMessage(
            beaconId: beaconId,
            userId: authorId,
            body: text,
            explicitMentionUserIds: mentionUserIds,
            explicitMentionOffsets: mentionOffsets,
            explicitMentionLengths: mentionLengths,
            savedAttachments: [for (final row in saved) row.upload],
            suppressMentionNotifyFor: recipientIds.toSet(),
          );
          rootMessageId = message['id']! as String;
        }
        await _beaconRepository.deletePostDraftAttachments(beaconId);
        await _beaconRepository.clearPostDraftComposerFields(beaconId);
        await _beaconRepository.setPostRootMessage(
          beaconId: beaconId,
          messageId: rootMessageId,
        );
        final expiresAt = await _beaconRepository.postExpiresAt(beaconId);
        return PostPublishResult(
          beaconId: beaconId,
          rootMessageId: rootMessageId,
          phantomInviteCodes: codes ?? const {},
          expiresAt: expiresAt,
        );
      },
    );
  }

  /// The files publishing the author's Post would send now.
  Future<List<PostDraftAttachment>> publicationAttachments({
    required String authorId,
    required String beaconId,
  }) async {
    await postForPublication(authorId: authorId, beaconId: beaconId);
    return _beaconRepository.postDraftAttachments(beaconId);
  }

  /// Called with the Post lock held, before opening it or creating its root.
  Future<List<PostDraftAttachment>> _publicationAttachments(
    String beaconId,
    String body,
  ) async {
    final saved = await _beaconRepository.postDraftAttachments(beaconId);
    if (body.isEmpty && saved.isEmpty) {
      throw const BeaconCreateException(
        description: 'A Chat needs text or an attachment',
      );
    }
    return saved;
  }

  /// Saves an upload on the author's Post draft, after its other
  /// attachments, up to the per-message attachment limit. The upload I/O
  /// runs before the transaction; a refused or failed save releases it.
  /// [beforeCommit] settles the caller's own record of the save in the same
  /// transaction; if it throws, nothing is saved.
  Future<String> addDraftAttachment({
    required String authorId,
    required String beaconId,
    required Stream<Uint8List> bytes,
    String? filename,
    String? mimeType,
    Future<void> Function(String attachmentId)? beforeCommit,
  }) async {
    await _postDraft(authorId: authorId, beaconId: beaconId);
    final upload = await _roomCase.prepareMessageAttachment(
      userId: authorId,
      bytes: bytes,
      uploadFilename: filename,
      uploadMimeType: mimeType,
    );
    if (upload == null) {
      throw const BeaconCreateException(description: 'Empty attachment');
    }
    final String id;
    try {
      id = await _attention.runAction(
        actorUserId: authorId,
        action: (_) async {
          await _postLock.lockForPostMutation(beaconId);
          await _postDraft(authorId: authorId, beaconId: beaconId);
          final saved = await _beaconRepository.postDraftAttachments(beaconId);
          if (saved.length >= kMaxRoomMessageAttachments) {
            throw const AttachmentLimitReachedException();
          }
          final id = await _beaconRepository.insertPostDraftAttachment(
            beaconId: beaconId,
            upload: upload,
          );
          await beforeCommit?.call(id);
          return id;
        },
      );
    } catch (_) {
      await _roomCase.discardUnsavedAttachment(upload, userId: authorId);
      rethrow;
    }
    await _roomCase.scheduleAttachmentHash(upload);
    return id;
  }

  /// Removes one attachment from the author's Post draft; its image goes to
  /// the image-object GC and its file leaves storage after the commit.
  Future<void> removeDraftAttachment({
    required String authorId,
    required String beaconId,
    required String attachmentId,
  }) async {
    final removed = await _attention.runAction(
      actorUserId: authorId,
      action: (_) async {
        await _postLock.lockForPostMutation(beaconId);
        await _postDraft(authorId: authorId, beaconId: beaconId);
        final row = await _beaconRepository.deletePostDraftAttachment(
          beaconId: beaconId,
          attachmentId: attachmentId,
        );
        if (row == null) {
          throw IdNotFoundException(
            id: attachmentId,
            description: 'Attachment not found',
          );
        }
        return row;
      },
    );
    await _roomCase.discardUploadedAttachment(removed.upload, userId: authorId);
  }

  /// One attachment of the author's Post draft.
  Future<PostDraftAttachment> draftAttachment({
    required String authorId,
    required String beaconId,
    required String attachmentId,
  }) async {
    await _postDraft(authorId: authorId, beaconId: beaconId);
    return (await _beaconRepository.postDraftAttachments(
          beaconId,
        )).where((row) => row.id == attachmentId).firstOrNull ??
        (throw IdNotFoundException(
          id: attachmentId,
          description: 'Attachment not found',
        ));
  }

  /// [draftAttachment] with its stored bytes.
  Future<({PostDraftAttachment attachment, Uint8List bytes})>
  draftAttachmentContent({
    required String authorId,
    required String beaconId,
    required String attachmentId,
  }) async {
    final attachment = await draftAttachment(
      authorId: authorId,
      beaconId: beaconId,
      attachmentId: attachmentId,
    );
    return (
      attachment: attachment,
      bytes: await _roomCase.uploadedAttachmentBytes(attachment.upload),
    );
  }

  /// The author's Post while it is still a draft; anything else is refused.
  Future<void> _postDraft({
    required String authorId,
    required String beaconId,
  }) async {
    final post = await postForPublication(
      authorId: authorId,
      beaconId: beaconId,
    );
    if (post.status != BeaconStatus.draft) {
      throw const BeaconCreateException(description: 'Chat is not a draft');
    }
  }

  /// Read omitted composer values under the caller's draft transaction.
  Future<({BeaconForwardPolicyValue policy, int? hours})> draftSettings({
    required String authorId,
    required String beaconId,
  }) async {
    await _postLock.lockForPostMutation(beaconId);
    final post = await postForPublication(
      authorId: authorId,
      beaconId: beaconId,
    );
    return (
      policy: post.forwardPolicy,
      hours: await _beaconRepository.postDraftLifetimeHours(beaconId),
    );
  }

  /// Autosave until the owned Post's root message commits, including recovery
  /// after a failed delivery.
  Future<String> updatePostDraft({
    required String authorId,
    required String beaconId,
    required String body,
    required BeaconForwardPolicyValue forwardPolicy,
    void Function(String? icon, String? color)? onHeroSaved,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    int? lifetimeHours,
  }) async {
    if (lifetimeHours != null &&
        (lifetimeHours < BeaconPostLifetime.minHours ||
            lifetimeHours > BeaconPostLifetime.maxHours)) {
      throw const PostLifetimeInvalidException();
    }
    final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    if (beacon.author.id != authorId) {
      throw const UnauthorizedException(
        description: 'Only the author can update a Chat draft',
      );
    }
    if (beacon.kind != BeaconKind.post) {
      throw const BeaconCreateException(description: 'Not a Chat');
    }
    if (!_isEditablePostDraft(beacon)) {
      throw const BeaconCreateException(
        description: 'Chat is not an editable draft',
      );
    }
    final text = BeaconCreationPolicy.normalizeStandaloneDescription(
      body,
      kind: BeaconKind.post,
      draft: true,
    );
    await _attention.runAction<void>(
      actorUserId: authorId,
      action: (_) async {
        await _postLock.lockForPostMutation(beaconId);
        final current = await _beaconRepository.getBeaconById(
          beaconId: beaconId,
        );
        if (current.author.id != authorId ||
            current.kind != BeaconKind.post ||
            !_isEditablePostDraft(current)) {
          throw const BeaconCreateException(
            description: 'Chat is not an editable draft',
          );
        }
        await _beaconRepository.updatePostDraft(
          hero: hero,
          beaconId: beaconId,
          userId: authorId,
          description: text,
          forwardPolicy: forwardPolicy,
          lifetimeHours: lifetimeHours,
        );
        onHeroSaved?.call(
          hero.icon == null ? current.heroIconId : hero.icon?.value,
          hero.color == null ? current.heroColorId : hero.color?.value,
        );
      },
    );
    return beaconId;
  }

  bool _isEditablePostDraft(BeaconEntity beacon) =>
      beacon.status == BeaconStatus.draft ||
      (beacon.status == BeaconStatus.open && beacon.postRootMessageId == null);

  Future<BeaconEntity> postForPublication({
    required String authorId,
    required String beaconId,
  }) async {
    final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    if (beacon.author.id != authorId) {
      throw const UnauthorizedException(
        description: 'Only the author can publish a Chat',
      );
    }
    if (beacon.kind != BeaconKind.post) {
      throw const BeaconCreateException(description: 'Not a Chat');
    }
    if (beacon.status != BeaconStatus.draft &&
        beacon.status != BeaconStatus.open) {
      throw const BeaconCreateException(
        description: 'Chat is not a draft',
      );
    }
    return beacon;
  }

  Future<PostPublishResult?> _publishedResult(BeaconEntity beacon) async {
    final root = beacon.postRootMessageId;
    if (beacon.status != BeaconStatus.open || root == null) return null;
    final expiresAt = await _beaconRepository.postExpiresAt(beacon.id);
    return PostPublishResult(
      beaconId: beacon.id,
      rootMessageId: root,
      alreadyPublished: true,
      phantomInviteCodes: await _beaconRepository.postPendingInviteCodes(
        postId: beacon.id,
        authorId: beacon.author.id,
      ),
      expiresAt: expiresAt,
    );
  }

  /// The author ends the open Post early: [expiresAt] must be after now and
  /// before the current end.
  Future<void> shorten({
    required String userId,
    required String beaconId,
    required DateTime expiresAt,
  }) => _attention.runAction(
    actorUserId: userId,
    action: (_) async {
      await _postLock.lockForPostMutation(beaconId);
      final current = await _requireOpenOwnPost(
        userId: userId,
        beaconId: beaconId,
      );
      if (!expiresAt.isAfter(DateTime.now())) {
        throw const PostLifetimeInvalidException();
      }
      if (!expiresAt.isBefore(current)) {
        throw const PostLifetimeExtendException();
      }
      await _beaconRepository.setPostExpiresAt(
        postId: beaconId,
        expiresAt: expiresAt,
      );
    },
  );

  /// The author closes the open Post now.
  Future<void> close({required String userId, required String beaconId}) =>
      _attention.runAction(
        actorUserId: userId,
        action: (_) async {
          await _postLock.lockForPostMutation(beaconId);
          await _requireOpenOwnPost(userId: userId, beaconId: beaconId);
          await PostCloseOperation(
            _beaconRepository,
          ).closeByAuthor(postId: beaconId, actorId: userId);
        },
      );

  /// Returns the `expires_at` of [beaconId] after checking that it is an open,
  /// not yet expired Post written by [userId]; the caller holds the Post lock.
  Future<DateTime> _requireOpenOwnPost({
    required String userId,
    required String beaconId,
  }) async {
    final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
    if (beacon.author.id != userId) {
      throw const UnauthorizedException(
        description: 'Only the author can change a Chat lifetime',
      );
    }
    final expiresAt = await _beaconRepository.postExpiresAt(beaconId);
    if (beacon.kind != BeaconKind.post ||
        beacon.status != BeaconStatus.open ||
        expiresAt == null ||
        !expiresAt.isAfter(DateTime.now())) {
      throw const PostNotOpenException();
    }
    return expiresAt;
  }

  /// An addressee steps out of a Post (or of a Request converted from one).
  Future<void> leave({required String userId, required String beaconId}) =>
      _addresseeAction(
        userId: userId,
        beaconId: beaconId,
        action: _beaconRepository.leavePostAsAddressee,
      );

  /// An addressee who left comes back.
  Future<void> returnTo({required String userId, required String beaconId}) =>
      _addresseeAction(
        userId: userId,
        beaconId: beaconId,
        action: _beaconRepository.returnToPostAsAddressee,
      );

  Future<void> _addresseeAction({
    required String userId,
    required String beaconId,
    required Future<void> Function({
      required String beaconId,
      required String userId,
    })
    action,
  }) => _attention.runAction(
    actorUserId: userId,
    action: (_) async {
      await _postLock.lockForPostMutation(beaconId);
      final beacon = await _beaconRepository.getBeaconById(beaconId: beaconId);
      if (beacon.kind == BeaconKind.post &&
          beacon.status != BeaconStatus.open &&
          beacon.status != BeaconStatus.closed) {
        throw const PostNotOpenException();
      }
      if (!await _beaconRepository.isPostAddressee(
        beaconId: beaconId,
        userId: userId,
      )) {
        throw const UnauthorizedException(
          description: 'Only an addressee can leave or return to a Chat',
        );
      }
      await action(beaconId: beaconId, userId: userId);
    },
  );
}

/// The draft's attachments differ from the ones an agent's call approved.
final class PostDraftChangedException implements Exception {
  const PostDraftChangedException();
}
