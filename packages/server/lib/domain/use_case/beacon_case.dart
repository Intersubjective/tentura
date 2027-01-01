import 'dart:async';
import 'dart:typed_data';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/coordinates.dart';

import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/beacon_status_transition.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/beacon_lineage_visibility.dart';
import 'package:tentura_server/domain/policy/beacon_creation_policy.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/image_object_gc_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/request_change_log_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/plan_attention_case.dart';
import 'package:tentura_server/domain/port/beacon_child_create_port.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/policy/post_expiry_policy.dart';
import 'package:tentura_server/utils/id.dart';

import '../entity/beacon_entity.dart';
import '../entity/gql_public/beacon_cancel_result.dart';
import '../entity/gql_public/beacon_image_added_result.dart';
import '../entity/gql_public/beacon_image_staged_result.dart';
import '../entity/prepared_fact_copy.dart';
import '../entity/task_entity.dart';
import '../entity/uploaded_room_attachment.dart';
import '_use_case_base.dart';

const kMaxImagesPerBeacon = 10;

/// Restrict agent deletion to the state the caller explicitly chose.
enum BeaconDeletionScope { any, requestDraft, publishedRequest }

/// Stage rows older than this are eligible for the expiry sweep (§3.3).
const kBeaconStageExpiry = Duration(hours: 24);

BeaconCoverSource _parseCoverSourceStrict(int wireValue) {
  for (final source in BeaconCoverSource.values) {
    if (source.wireValue == wireValue) return source;
  }
  throw const BeaconMediaInvalidException();
}

/// Resolves the thumb id to persist for [BeaconCase.setMedia].
String? _resolveCoverThumbId({
  required BeaconEntity locked,
  required String? coverImageId,
  required bool thumbArgPresent,
  required String? thumbArgValue,
  required Set<String> stagedIds,
}) {
  final String? resolved;
  if (!thumbArgPresent) {
    if (coverImageId != locked.coverImageId) {
      resolved = null;
    } else {
      resolved = locked.coverThumbImageId;
    }
  } else {
    resolved = thumbArgValue;
  }

  if (resolved == null || resolved.isEmpty) {
    if (coverImageId == null && thumbArgPresent && thumbArgValue != null) {
      throw const BeaconMediaInvalidException();
    }
    return null;
  }

  if (coverImageId == null) {
    throw const BeaconMediaInvalidException();
  }

  for (final image in locked.images) {
    if (image.id == resolved) {
      throw const BeaconMediaInvalidException();
    }
  }

  final isCurrent = resolved == locked.coverThumbImageId;
  final isStaged = stagedIds.contains(resolved);
  if (!isCurrent && !isStaged) {
    throw const BeaconImageNotAttachedException();
  }

  if (coverImageId != locked.coverImageId &&
      resolved == locked.coverThumbImageId) {
    throw const BeaconMediaInvalidException();
  }

  return resolved;
}

typedef DraftFileCleanup = Future<void> Function();

@Singleton(order: 2)
final class BeaconCase extends UseCaseBase {
  @FactoryMethod(preResolve: true)
  static Future<BeaconCase> createInstance(
    Env env,
    Logger logger,
    BeaconRepositoryPort beaconRepository,
    ImageRepositoryPort imageRepository,
    ImageObjectGcPort imageObjectGc,
    TaskRepositoryPort tasksRepository,
    CommitmentQueryCase commitmentQueryCase,
    BeaconAccessGuard guard,
    BeaconHierarchyRepositoryPort hierarchyRepository,
    BeaconChildCreatePort childCreateCase,
    BeaconLifecycleEffectsCase lifecycleEffects,
    AttentionIntentCase attentionIntents,
    TransactionalAttentionCase attention,
    RemoteStoragePort remoteStorage, {
    required ClosureRepositoryPort closureRepository,
    // Nullable for test construction. Injectable ignores nullable
    // dependencies when ordering, so these rely on their `order: 1` being
    // registered before this `order: 2` case.
    BeaconPlanCase? beaconPlan,
    PlanAttentionCase? planAttention,
    RequestChangeLogPort? changeLog,
    BeaconFactCardCase? factCards,
  }) async => BeaconCase(
    beaconRepository,
    imageRepository,
    imageObjectGc,
    tasksRepository,
    commitmentQueryCase,
    guard,
    hierarchyRepository,
    childCreateCase,
    lifecycleEffects,
    attentionIntents: attentionIntents,
    attention: attention,
    remoteStorage: remoteStorage,
    closureRepository: closureRepository,
    beaconPlan: beaconPlan,
    planAttention: planAttention,
    changeLog: changeLog,
    factCards: factCards,
    env: env,
    logger: logger,
  );

  BeaconCase(
    this._beaconRepository,
    this._imageRepository,
    this._imageObjectGc,
    this._tasksRepository,
    this._commitmentQueryCase,
    this._guard,
    this._hierarchyRepository,
    this._childCreateCase,
    this._lifecycleEffects, {
    required this._closureRepository,
    required super.env,
    required super.logger,
    AttentionIntentCase? attentionIntents,
    TransactionalAttentionCase? attention,
    this._remoteStorage,
    this._beaconPlan,
    this._planAttention,
    this._changeLog,
    this._factCards,
  }) : _attentionIntents = attentionIntents,
       _attention = attention;

  final BeaconRepositoryPort _beaconRepository;

  final ImageRepositoryPort _imageRepository;

  final ImageObjectGcPort _imageObjectGc;

  final TaskRepositoryPort _tasksRepository;

  final CommitmentQueryCase _commitmentQueryCase;

  final BeaconAccessGuard _guard;

  final BeaconHierarchyRepositoryPort _hierarchyRepository;

  final ClosureRepositoryPort _closureRepository;

  final BeaconChildCreatePort _childCreateCase;

  final BeaconLifecycleEffectsCase _lifecycleEffects;

  final AttentionIntentCase? _attentionIntents;

  final TransactionalAttentionCase? _attention;

  /// Removes a discarded Post draft's attachment files after the commit;
  /// nullable for test construction.
  final RemoteStoragePort? _remoteStorage;

  final BeaconPlanCase? _beaconPlan;

  final PlanAttentionCase? _planAttention;

  /// #528 — the title-change line in General; nullable for test
  /// construction.
  final RequestChangeLogPort? _changeLog;

  /// Copies the facts ticked in a fork (plan §5.6); nullable for test
  /// construction.
  final BeaconFactCardCase? _factCards;

  /// Spam control: reject when an author has created too many beacons within
  /// the configured trailing window.
  Future<void> _enforceCreateRateLimit(String userId) async {
    final recent = await _beaconRepository.countRecentByAuthor(
      userId: userId,
      window: env.beaconCreateRateWindow,
    );
    if (recent >= env.beaconCreateMaxPerUser) {
      logger.info('beacon create rate-limited for user $userId');
      throw const RateLimitedException(
        description: 'Too many requests created recently, please wait',
      );
    }
  }

  Future<BeaconEntity> create({
    required String userId,
    required String title,
    String? description,
    String? context,
    String? tags,
    String? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    bool primaryNeedSlugProvided = false,
    DateTime? endAt,
    DateTime? deadlineDate,
    DateTime? startAt,
    Coordinates? coordinates,
    Stream<Uint8List>? imageBytes,
    bool draft = false,
    String? addressLabel,
    bool? isDiscoverable,
    BeaconKind kind = BeaconKind.request,
    BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
    String? clientOpId,
  }) async {
    final asDraft = draft || kind == BeaconKind.post;
    BeaconCreationPolicy.assertKindFields(
      kind: kind,
      title: title,
      description: description,
      isDiscoverable: isDiscoverable ?? kind == BeaconKind.request,
      needs: kind == BeaconKind.post
          ? needs
                ?.split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toSet()
          : null,
      primaryNeedSlug: primaryNeedSlug,
      startAt: startAt,
      endAt: endAt,
      hasCover: imageBytes != null,
    );
    BeaconCreationPolicy.assertTimingShape(
      startAt: startAt,
      endAt: endAt,
      deadlineDate: deadlineDate,
    );
    await _enforceCreateRateLimit(userId);
    final imageIds = <String>[];

    try {
      if (imageBytes != null) {
        final imageId = await _imageRepository.put(
          authorId: userId,
          bytes: imageBytes,
        );
        imageIds.add(imageId);
        await _tasksRepository.schedule(
          TaskEntity(
            details: TaskCalculateImageHashDetails(imageId: imageId),
          ),
        );
      }

      final desc = BeaconCreationPolicy.normalizeStandaloneDescription(
        description,
        kind: kind,
        draft: asDraft,
      );
      return await _beaconRepository.createBeacon(
        authorId: userId,
        title: title,
        imageIds: imageIds.isEmpty ? null : imageIds,
        context: (context?.isEmpty ?? true) ? null : context,
        description: desc,
        latitude: coordinates?.lat,
        longitude: coordinates?.long,
        tags: (tags?.isEmpty ?? true) ? null : tags?.split(',').toSet(),
        hero: hero,
        startAt: startAt,
        endAt: endAt,
        deadlineDate: deadlineDate,
        status: asDraft ? BeaconStatus.draft : null,
        addressLabel: BeaconCreationPolicy.trimOrNull(addressLabel),
        isDiscoverable: isDiscoverable ?? kind == BeaconKind.request,
        kind: kind,
        forwardPolicy: forwardPolicy,
        clientOpId: clientOpId,
      );
    } catch (_) {
      for (final imageId in imageIds) {
        await _imageRepository.compensateOrphanedUpload(
          imageId: imageId,
          authorId: userId,
        );
      }
      rethrow;
    }
  }

  /// Publishes a draft beacon (state 3 → 0) and emits a `beaconPublished` event.
  Future<BeaconEntity> publishDraft({
    required String userId,
    required String beaconId,
  }) async {
    final beacon = await _beaconRepository.getBeaconById(
      beaconId: beaconId,
      filterByUserId: userId,
    );
    final plan = _beaconPlan;
    final attention = _attention;
    final wasDraft = beacon.status == BeaconStatus.draft;
    // A draft may have been saved without a description (#340); publishing
    // applies the standalone rule.
    if (wasDraft && beacon.parentBeaconId == null) {
      BeaconCreationPolicy.normalizeStandaloneDescription(
        beacon.description,
        kind: beacon.kind,
      );
    }
    if (beacon.parentBeaconId != null) {
      final published = await _childCreateCase.publishDraft(
        actorUserId: userId,
        childBeaconId: beaconId,
      );
      // The child publish owns its transaction (and its retry handling), so
      // the plan's first obligations follow in their own.
      if (plan != null && attention != null && wasDraft) {
        await attention.runAction<void>(
          actorUserId: userId,
          action: (transaction) => plan.onPublished(
            transaction: transaction,
            beaconId: beaconId,
            actorId: userId,
          ),
        );
      }
      return published;
    }
    if (plan == null || attention == null || !wasDraft) {
      return _beaconRepository.publishDraft(id: beaconId, actorId: userId);
    }
    // One transaction: the publish and the plan's first obligations (and,
    // for a fork copy, its «План скопирован» line). The repository opens its
    // transaction with the same actor, so it joins this one.
    return attention.runAction(
      actorUserId: userId,
      action: (transaction) async {
        final published = await _beaconRepository.publishDraft(
          id: beaconId,
          actorId: userId,
        );
        await plan.onPublished(
          transaction: transaction,
          beaconId: beaconId,
          actorId: userId,
        );
        return published;
      },
    );
  }

  /// Persists edits to a draft beacon (state 3).
  Future<BeaconEntity> updateDraft({
    required String userId,
    required String beaconId,
    required String title,
    String? description,
    String? context,
    String? tags,
    String? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    bool primaryNeedSlugProvided = false,
    DateTime? endAt,
    DateTime? deadlineDate,
    DateTime? startAt,
    Coordinates? coordinates,
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) async {
    BeaconCreationPolicy.assertTimingShape(
      startAt: startAt,
      endAt: endAt,
      deadlineDate: deadlineDate,
    );
    final desc = BeaconCreationPolicy.normalizeStandaloneDescription(
      description,
      draft: true,
    );
    final beacon = await _beaconRepository.updateDraftBeacon(
      beaconId: beaconId,
      userId: userId,
      title: title,
      description: desc,
      context: context,
      tags: (tags?.isEmpty ?? true) ? null : tags?.split(',').toSet(),
      hero: hero,
      latitude: coordinates?.lat,
      longitude: coordinates?.long,
      startAt: startAt,
      endAt: endAt,
      deadlineDate: deadlineDate,
      addressLabel: BeaconCreationPolicy.trimOrNull(addressLabel),
      isDiscoverable: isDiscoverable,
      isDiscoverableProvided: isDiscoverableProvided,
    );
    return beacon;
  }

  /// Updates an open (published) beacon.
  Future<BeaconEntity> update({
    required String userId,
    required String beaconId,
    required String title,
    String? description,
    String? context,
    String? tags,
    String? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    bool primaryNeedSlugProvided = false,
    DateTime? endAt,
    DateTime? deadlineDate,
    DateTime? startAt,
    Coordinates? coordinates,
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) async {
    BeaconCreationPolicy.assertTimingShape(
      startAt: startAt,
      endAt: endAt,
      deadlineDate: deadlineDate,
    );
    final desc = BeaconCreationPolicy.normalizeStandaloneDescription(
      description,
    );
    // The row is locked before the old values are read, and this enclosing
    // transaction also commits the occurrence/receipts/channel work and the
    // edit lines (#528): the observed old title and schedule are the
    // serialised values, so two overlapping edits cannot both read the same
    // "before".
    return _attention!.runAction(
      actorUserId: userId,
      action: (transaction) => _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (_) async {
          final before = await _beaconRepository.getBeaconById(
            beaconId: beaconId,
            filterByUserId: userId,
          );
          final updated = await _beaconRepository.updateBeacon(
            beaconId: beaconId,
            userId: userId,
            title: title,
            description: desc,
            context: context,
            tags: (tags?.isEmpty ?? true) ? null : tags?.split(',').toSet(),
            hero: hero,
            latitude: coordinates?.lat,
            longitude: coordinates?.long,
            startAt: startAt,
            endAt: endAt,
            deadlineDate: deadlineDate,
            addressLabel: BeaconCreationPolicy.trimOrNull(addressLabel),
            isDiscoverable: isDiscoverable,
            isDiscoverableProvided: isDiscoverableProvided,
          );
          // #528: a renamed Request says so in its discussion, so a member
          // coming back is not left with a header that silently changed.
          await _changeLog?.recordEdit(
            beaconId: beaconId,
            actorId: userId,
            field: RequestEditField.title,
            from: before.title,
            to: updated.title,
          );
          final deadlineChanged =
              before.endAt != updated.endAt ||
              before.deadlineDate != updated.deadlineDate;
          if (deadlineChanged || before.startAt != updated.startAt) {
            await _changeLog?.recordScheduleChange(
              beaconId: beaconId,
              actorId: userId,
              startAt: updated.startAt,
              endAt: updated.endAt,
              deadlineDate: updated.deadlineDate,
            );
          }
          if (deadlineChanged) {
            final recipients = await _commitmentQueryCase
                .currentCommitterUserIds(
                  beaconId,
                );
            await transaction.record(
              await _attentionIntents!.deadlineChanged(
                beaconId: beaconId,
                actorUserId: userId,
                participantUserIds: recipients,
                oldEndAt: before.endAt,
                newEndAt: updated.endAt,
                deadlineDate: updated.deadlineDate,
                sourceEventKey: 'deadline_changed:${generateId('A')}',
              ),
            );
          }
          return updated;
        },
      ),
    );
  }

  /// Legacy immediate-attach bridge (§3.3). Hardened: precheck owner before
  /// upload, re-authorize and cap-check under the beacon lock, and
  /// post-rollback compensation.
  Future<BeaconImageAddedResult> addImage({
    required String beaconId,
    required String userId,
    required Stream<Uint8List> imageBytes,
  }) async {
    await _beaconRepository.getBeaconById(
      beaconId: beaconId,
      filterByUserId: userId,
    );

    final imageId = await _imageRepository.put(
      authorId: userId,
      bytes: imageBytes,
    );

    final BeaconEntity beacon;
    try {
      beacon = await _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (locked) async {
          if (locked.author.id != userId) {
            throw EvaluationException(
              code: EvaluationExceptionCode.notEligible,
            );
          }
          final snapshot = await _beaconRepository.getMediaSnapshot(beaconId);
          if (snapshot.combinedCount >= kMaxImagesPerBeacon) {
            throw const BeaconCreateException(
              description: 'Maximum images per request reached',
            );
          }
          await _beaconRepository.addImage(
            beaconId: beaconId,
            imageId: imageId,
            position: snapshot.attachedImageIds.length,
          );
          if (locked.coverImageId == null) {
            await _beaconRepository.setCover(
              beaconId: beaconId,
              coverImageId: imageId,
              coverSource: locked.coverSource,
            );
          }
          return _beaconRepository.getBeaconById(
            beaconId: beaconId,
            filterByUserId: userId,
          );
        },
      );
    } catch (_) {
      await _imageRepository.compensateOrphanedUpload(
        imageId: imageId,
        authorId: userId,
      );
      rethrow;
    }

    await _tasksRepository.scheduleImageHashNonFatal(imageId, logger: logger);

    return BeaconImageAddedResult(imageId: imageId, beacon: beacon);
  }

  /// Uploads an invisible stage image (§3.3). No reader of the beacon can see
  /// the stage until [setMedia] promotes it.
  /// For [buffered] inputs, check the limit before touching storage. Never
  /// hold the Request lock while waiting for a client to stream its upload.
  Future<BeaconImageStagedResult> stageImage({
    required String beaconId,
    required String userId,
    required Stream<Uint8List> imageBytes,
    bool buffered = false,
  }) async {
    final beacon = await _beaconRepository.getBeaconById(
      beaconId: beaconId,
      filterByUserId: userId,
    );

    BeaconKindPolicy.requireRequest(beacon);

    Future<String> upload() => _imageRepository.put(
      authorId: userId,
      bytes: imageBytes,
    );
    var uploaded = buffered ? null : await upload();
    final String imageId;
    try {
      imageId = await _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (locked) async {
          if (locked.author.id != userId) {
            throw EvaluationException(
              code: EvaluationExceptionCode.notEligible,
            );
          }
          BeaconKindPolicy.requireRequest(locked);
          final snapshot = await _beaconRepository.getMediaSnapshot(beaconId);
          if (snapshot.combinedCount >= kMaxImagesPerBeacon) {
            throw const AttachmentLimitReachedException();
          }
          final id = uploaded ??= await upload();
          final ownedIds = await _imageRepository.listOwnedIds(
            authorId: userId,
          );
          if (!ownedIds.contains(id)) {
            throw IdNotFoundException(id: id);
          }
          await _beaconRepository.insertStage(
            beaconId: beaconId,
            imageId: id,
          );
          return id;
        },
      );
    } catch (_) {
      if (uploaded case final id?) {
        await _imageRepository.compensateOrphanedUpload(
          imageId: id,
          authorId: userId,
        );
      }
      rethrow;
    }

    await _tasksRepository.scheduleImageHashNonFatal(imageId, logger: logger);

    return BeaconImageStagedResult(imageId: imageId, beaconId: beaconId);
  }

  /// Reconciles attached media to exactly [imageIds], promoting any staged
  /// ids, then sets the cover (§3.3). Strictly validated (§3.5).
  /// With [append], [imageIds] must contain only new stages. Preserve all
  /// existing photos and unused stages, and keep the current cover metadata
  /// unless [coverImageId] selects a new photo (or there is no cover yet).
  Future<BeaconEntity> setMedia({
    required String beaconId,
    required String userId,
    required List<String> imageIds,
    required int coverSource,
    String? coverImageId,
    String? coverThumbImageId,
    bool coverThumbImageIdPresent = false,
    bool append = false,
  }) => _beaconRepository.runInBeaconStateTransaction(
    beaconId: beaconId,
    userId: userId,
    fn: (locked) async {
      if (locked.author.id != userId) {
        throw EvaluationException(
          code: EvaluationExceptionCode.notEligible,
        );
      }

      BeaconKindPolicy.requireRequest(locked);

      final desired = imageIds.toSet();
      if (desired.length != imageIds.length ||
          imageIds.length > kMaxImagesPerBeacon) {
        throw const BeaconMediaInvalidException();
      }

      final resolvedCoverSource = _parseCoverSourceStrict(coverSource);

      final snapshot = await _beaconRepository.getMediaSnapshot(beaconId);
      if (append) {
        if (imageIds.isEmpty ||
            snapshot.combinedCount > kMaxImagesPerBeacon ||
            coverThumbImageIdPresent ||
            desired.any(
              (id) =>
                  !snapshot.stagedImageIds.contains(id) ||
                  snapshot.attachedImageIds.contains(id),
            ) ||
            (coverImageId != null && !desired.contains(coverImageId))) {
          throw const BeaconMediaInvalidException();
        }

        // Read, validate and promote under the same lock as replacement.
        // replaceMedia would discard stages belonging to another append.
        // Legacy removals can leave position gaps; normalize before appending.
        await _beaconRepository.reorderImages(
          beaconId: beaconId,
          imageIds: snapshot.attachedImageIds,
        );
        for (var i = 0; i < imageIds.length; i++) {
          final id = imageIds[i];
          await _beaconRepository.deleteStage(imageId: id);
          await _beaconRepository.addImage(
            beaconId: beaconId,
            imageId: id,
            position: snapshot.attachedImageIds.length + i,
          );
        }
        final newCover = coverImageId ?? locked.coverImageId ?? imageIds.first;
        if (newCover != locked.coverImageId) {
          await _beaconRepository.setCover(
            beaconId: beaconId,
            coverImageId: newCover,
            coverSource: BeaconCoverSource.photo,
          );
          final oldThumb = locked.coverThumbImageId;
          if (oldThumb != null && oldThumb.isNotEmpty) {
            await _imageObjectGc.enqueue(imageId: oldThumb, authorId: userId);
            await _imageRepository.deleteOwnedRow(
              imageId: oldThumb,
              authorId: userId,
            );
          }
        }
        return _beaconRepository.getBeaconById(
          beaconId: beaconId,
          filterByUserId: userId,
        );
      }
      final available = {
        ...snapshot.attachedImageIds,
        ...snapshot.stagedImageIds,
      };
      for (final id in desired) {
        if (!available.contains(id)) {
          throw const BeaconImageNotAttachedException();
        }
      }

      if (coverImageId == null) {
        if (imageIds.isNotEmpty) throw const BeaconMediaInvalidException();
      } else {
        if (imageIds.isEmpty) throw const BeaconMediaInvalidException();
        if (!desired.contains(coverImageId)) {
          throw const BeaconCoverNotAttachedException();
        }
      }

      final resolvedThumb = _resolveCoverThumbId(
        locked: locked,
        coverImageId: coverImageId,
        thumbArgPresent: coverThumbImageIdPresent,
        thumbArgValue: coverThumbImageId,
        stagedIds: snapshot.stagedImageIds,
      );

      final oldThumb = locked.coverThumbImageId;

      final removedIds = await _beaconRepository.replaceMedia(
        beaconId: beaconId,
        imageIds: imageIds,
        coverImageId: coverImageId,
        coverSource: resolvedCoverSource,
        coverThumbImageId: resolvedThumb,
      );
      for (final removedId in removedIds) {
        // Never collect the image that just became the cover thumbnail.
        if (removedId == resolvedThumb) continue;
        await _imageObjectGc.enqueue(imageId: removedId, authorId: userId);
        await _imageRepository.deleteOwnedRow(
          imageId: removedId,
          authorId: userId,
        );
      }
      if (oldThumb != null &&
          oldThumb.isNotEmpty &&
          oldThumb != resolvedThumb) {
        await _imageObjectGc.enqueue(imageId: oldThumb, authorId: userId);
        await _imageRepository.deleteOwnedRow(
          imageId: oldThumb,
          authorId: userId,
        );
      }

      return _beaconRepository.getBeaconById(
        beaconId: beaconId,
        filterByUserId: userId,
      );
    },
  );

  /// Retained and hardened for legacy clients; the new save path never calls
  /// this. Enqueues GC and deletes the actor-owned image row in the same
  /// transaction, and re-selects the lowest remaining cover when needed.
  Future<bool> removeImage({
    required String beaconId,
    required String imageId,
    required String userId,
  }) => _beaconRepository.runInBeaconStateTransaction(
    beaconId: beaconId,
    userId: userId,
    fn: (locked) async {
      if (locked.author.id != userId) {
        throw EvaluationException(
          code: EvaluationExceptionCode.notEligible,
        );
      }
      final attachedIds = [for (final image in locked.images) image.id];
      if (!attachedIds.contains(imageId)) {
        throw const BeaconImageNotAttachedException();
      }

      await _imageObjectGc.enqueue(imageId: imageId, authorId: userId);
      await _imageRepository.deleteOwnedRow(
        imageId: imageId,
        authorId: userId,
      );

      if (locked.coverImageId == imageId) {
        final remaining = attachedIds.where((id) => id != imageId);
        await _beaconRepository.setCover(
          beaconId: beaconId,
          coverImageId: remaining.isEmpty ? null : remaining.first,
          coverSource: locked.coverSource,
        );
      }

      return true;
    },
  );

  /// Retained and hardened for legacy clients; the new save path never calls
  /// this. Requires the supplied set to exactly equal the attached set.
  Future<bool> reorderImages({
    required String beaconId,
    required String userId,
    required List<String> imageIds,
  }) => _beaconRepository.runInBeaconStateTransaction(
    beaconId: beaconId,
    userId: userId,
    fn: (locked) async {
      if (locked.author.id != userId) {
        throw EvaluationException(
          code: EvaluationExceptionCode.notEligible,
        );
      }
      final attachedIds = {for (final image in locked.images) image.id};
      final desired = imageIds.toSet();
      if (desired.length != imageIds.length ||
          desired.length != attachedIds.length ||
          !attachedIds.containsAll(desired)) {
        throw const BeaconMediaInvalidException();
      }

      await _beaconRepository.reorderImages(
        beaconId: beaconId,
        imageIds: imageIds,
      );

      return true;
    },
  );

  /// Copies a visible source into a new draft of the same kind: a Request as
  /// [forkRequest] does, a Post by its text and attachments alone. A Post
  /// takes no plan or facts; [copyPlan], [planStepTimes] and [factIds] are
  /// ignored for it.
  Future<BeaconEntity> fork({
    required String sourceId,
    required String userId,
    bool copyPlan = false,
    Map<String, ({DateTime? startAt, DateTime? endAt})> planStepTimes =
        const {},
    List<String> factIds = const [],
  }) async {
    final source = await _beaconRepository.getBeaconById(beaconId: sourceId);
    return switch (source.kind) {
      BeaconKind.post => _copyPost(source: source, userId: userId),
      BeaconKind.request => forkRequest(
        sourceId: sourceId,
        userId: userId,
        copyPlan: copyPlan,
        planStepTimes: planStepTimes,
        factIds: factIds,
      ),
    };
  }

  /// The copy is an ordinary new Post draft: it keeps no link to the source,
  /// whose lineage would expose a private conversation, and its attachments
  /// are stored again under [userId].
  Future<BeaconEntity> _copyPost({
    required BeaconEntity source,
    required String userId,
  }) async {
    await _enforceCreateRateLimit(userId);
    await assertBeaconLineageSourceVisible(
      guard: _guard,
      beaconId: source.id,
      userId: userId,
    );
    final content = await _beaconRepository.postContent(source.id);
    final copies = <UploadedRoomAttachment>[];
    final BeaconEntity draft;
    try {
      for (final attachment in content.attachments) {
        copies.add(await _copyAttachment(attachment, userId: userId));
      }
      draft = await _attention!.runAction(
        actorUserId: userId,
        action: (_) async {
          final draft = await _beaconRepository.createBeacon(
            authorId: userId,
            title: '',
            description: content.body,
            hero: BeaconHeroPatch.copy(source),
            status: BeaconStatus.draft,
            isDiscoverable: false,
            kind: BeaconKind.post,
          );
          for (final upload in copies) {
            await _beaconRepository.insertPostDraftAttachment(
              beaconId: draft.id,
              upload: upload,
            );
          }
          return draft;
        },
      );
    } catch (_) {
      for (final copy in copies) {
        if (copy.imageId case final imageId?) {
          await _imageRepository.compensateOrphanedUpload(
            imageId: imageId,
            authorId: userId,
          );
        }
      }
      await _removeDraftFiles([for (final copy in copies) ?copy.storagePath]);
      rethrow;
    }
    for (final copy in copies) {
      if (copy.imageId case final imageId?) {
        await _tasksRepository.scheduleImageHashNonFatal(
          imageId,
          logger: logger,
        );
      }
    }
    return draft;
  }

  /// Stores the bytes of [source] again as an upload of [userId].
  Future<UploadedRoomAttachment> _copyAttachment(
    UploadedRoomAttachment source, {
    required String userId,
  }) async {
    String? imageId;
    String? storagePath;
    if (source.imageId case final id?) {
      imageId = await _imageRepository.put(
        authorId: userId,
        bytes: Stream.value(await _imageRepository.get(id: id)),
      );
    } else if (source.storagePath case final path?) {
      storagePath = await _imageRepository.copyFile(
        path: path,
        mime: source.mime,
      );
    }
    return (
      imageId: imageId,
      storagePath: storagePath,
      mime: source.mime,
      sizeBytes: source.sizeBytes,
      displayName: source.displayName,
    );
  }

  /// Creates a DRAFT Request from a visible one, copying reusable content only.
  ///
  /// With [copyPlan] the source's plan steps come along (plan §4.10) when the
  /// caller is admitted on the source; otherwise they are silently skipped.
  /// [planStepTimes] maps source step ids to the new start / end the client
  /// computed; a step without an entry is copied without time. Assignments
  /// and ticks are never copied.
  ///
  /// [factIds] are the source facts ticked to come along (plan §5.6): each
  /// one the caller may copy lands in the draft as a copy; any other is
  /// skipped (R1). The client compares the draft's facts with its ticks.
  ///
  /// [clientOpId] is stored on the draft, as for [create].
  Future<BeaconEntity> forkRequest({
    required String sourceId,
    required String userId,
    bool copyPlan = false,
    Map<String, ({DateTime? startAt, DateTime? endAt})> planStepTimes =
        const {},
    List<String> factIds = const [],
    String? clientOpId,
  }) async {
    await _enforceCreateRateLimit(userId);
    final source = await _beaconRepository.getBeaconById(beaconId: sourceId);
    BeaconKindPolicy.requireRequest(source);
    await assertBeaconLineageSourceVisible(
      guard: _guard,
      beaconId: sourceId,
      userId: userId,
    );

    final factCards = _factCards;
    var prepared = const <PreparedFactCopy>[];
    if (factIds.isNotEmpty && factCards != null) {
      prepared = (await factCards.prepareCopies(
        sourceFactCardIds: factIds,
        actorUserId: userId,
        skipUnavailable: true,
        requiredSourceBeaconId: source.id,
      )).prepared;
    }

    final imageIds = <String>[];
    String? mappedCoverImageId;
    try {
      if (source.author.id == userId && source.images.isNotEmpty) {
        for (final image in source.images) {
          final bytes = await _imageRepository.get(id: image.id);
          final newId = await _imageRepository.put(
            authorId: userId,
            bytes: Stream.value(bytes),
          );
          imageIds.add(newId);
          if (image.id == source.coverImageId) {
            mappedCoverImageId = newId;
          }
          await _tasksRepository.schedule(
            TaskEntity(
              details: TaskCalculateImageHashDetails(imageId: newId),
            ),
          );
        }
      }

      Future<BeaconEntity> create() => _beaconRepository.createBeacon(
        authorId: userId,
        title: source.title,
        description: source.description,
        context: source.context,
        latitude: source.coordinates?.lat,
        longitude: source.coordinates?.long,
        tags: source.tags,
        hero: BeaconHeroPatch.copy(source),
        coverImageId: mappedCoverImageId,
        coverSource: source.coverSource,
        status: BeaconStatus.draft,
        imageIds: imageIds.isEmpty ? null : imageIds,
        lineageParentBeaconId: source.id,
        lineageRootBeaconId: source.lineageRootBeaconId ?? source.id,
        isDiscoverable: source.isDiscoverable,
        clientOpId: clientOpId,
      );
      final plan = copyPlan ? _beaconPlan : null;
      final attention = _attention;
      if (attention == null && factCards != null && prepared.isNotEmpty) {
        // Test wiring without a transaction: the draft comes without facts.
        await factCards.compensatePreparedCopies(
          prepared,
          actorUserId: userId,
        );
        prepared = const [];
      }
      if (attention == null || (plan == null && prepared.isEmpty)) {
        return await create();
      }
      // One transaction: `createBeacon` and the fact insert open their own
      // with the same actor and join this one, so a failed copy leaves no
      // draft behind.
      final copies = prepared;
      final (draft, insertedIds) = await attention.runAction(
        actorUserId: userId,
        action: (_) async {
          final draft = await create();
          final insertedIds = factCards == null || copies.isEmpty
              ? const <String>[]
              : await factCards.insertPreparedCopies(
                  destinationBeaconId: draft.id,
                  actorUserId: userId,
                  prepared: copies,
                );
          await plan?.copyPlan(
            actorId: userId,
            sourceBeaconId: source.id,
            targetBeaconId: draft.id,
            stepTimes: planStepTimes,
          );
          return (draft, insertedIds);
        },
      );
      prepared = const [];
      if (factCards != null && copies.isNotEmpty) {
        await factCards.settleInsertedCopies(
          prepared: copies,
          insertedIds: insertedIds,
          actorUserId: userId,
        );
      }
      return draft;
    } catch (_) {
      for (final imageId in imageIds) {
        await _imageRepository.compensateOrphanedUpload(
          imageId: imageId,
          authorId: userId,
        );
      }
      if (factCards != null && prepared.isNotEmpty) {
        await factCards.compensatePreparedCopies(
          prepared,
          actorUserId: userId,
        );
      }
      rethrow;
    }
  }

  Future<void> _lockTerminationScope(String beaconId) async {
    await _hierarchyRepository.lockMutationScope();
    // Serialize with invite acceptance before either path can lock the row.
    await _closureRepository.lockRequest(beaconId);
  }

  /// Author cancels an open beacon with zero acknowledged committers (state 1).
  Future<BeaconCancelResult> beaconCancel({
    required String beaconId,
    required String userId,
  }) {
    Future<BeaconCancelResult> mutate(AttentionTransaction? transaction) async {
      await _lockTerminationScope(beaconId);
      return _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (beacon) async {
          BeaconKindPolicy.requireRequest(beacon);
          if (!beacon.status.isOpenFamily) {
            throw EvaluationException(
              code: EvaluationExceptionCode.beaconNotClosable,
              description: 'Request must be open to cancel',
            );
          }
          if (beacon.author.id != userId) {
            throw EvaluationException(
              code: EvaluationExceptionCode.notEligible,
              description: 'Only the author can cancel',
            );
          }
          if (await _commitmentQueryCase.everHadCommitter(beaconId)) {
            throw EvaluationException(
              code: EvaluationExceptionCode.beaconNotClosable,
              description: 'Cannot cancel a request that ever had a committer',
            );
          }
          final intent = transaction == null
              ? null
              : await _attentionIntents!.requestStatusChanged(
                  beaconId: beaconId,
                  fromStatus: beacon.status.name,
                  toStatus: BeaconStatus.cancelled.name,
                  actorUserId: userId,
                  sourceEventKey: 'request_status:${generateId('A')}',
                );
          await _lifecycleEffects.recordEligibleSourceTransition(
            sourceBeaconId: beaconId,
            fromStatus: beacon.status,
            toStatus: BeaconStatus.cancelled,
            occurredAt: DateTime.timestamp(),
            actorUserId: userId,
            reason: BeaconStatusTransitionReason.cancelled,
          );
          await _beaconRepository.recordBeaconStatusTransition(
            beaconId: beaconId,
            fromStatus: beacon.status,
            toStatus: BeaconStatus.cancelled,
            reason: BeaconLifecycleChangeReason.cancelled,
            actorId: userId,
          );
          // A cancelled Request owes no plan step (plan §4.6).
          await _planAttention?.onRequestStatusChanged(
            beaconId: beaconId,
            actorId: userId,
          );
          if (intent != null) {
            await transaction!.record(intent);
          }
          return BeaconCancelResult(
            id: beaconId,
            status: BeaconStatus.cancelled.smallintValue,
          );
        },
      );
    }

    return _attention!.runAction(actorUserId: userId, action: mutate);
  }

  /// One-way: switches an open Post from author-only to open forwarding.
  Future<bool> openForwarding({
    required String beaconId,
    required String userId,
  }) => _attention!.runAction(
    actorUserId: userId,
    action: (_) async {
      await _beaconRepository.lockPostForMutation(beaconId);
      return _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (beacon) async {
          if (beacon.author.id != userId) {
            throw const UnauthorizedException(
              description: 'Only the author can open forwarding',
            );
          }
          if (beacon.kind != BeaconKind.post) {
            throw const BeaconCreateException(
              description: 'Only a chat has a forwarding policy',
            );
          }
          if (beacon.status != BeaconStatus.open ||
              await isExpiredPost(_beaconRepository, beacon)) {
            throw const BeaconCreateException(
              description: 'Forwarding can be opened on an open chat only',
            );
          }
          if (beacon.forwardPolicy != BeaconForwardPolicyValue.closed) {
            throw const BeaconCreateException(
              description: 'Forwarding is already open',
            );
          }
          await _beaconRepository.setForwardPolicy(
            beaconId: beaconId,
            policy: BeaconForwardPolicyValue.open,
          );
          return true;
        },
      );
    },
  );

  Future<bool> deleteById({
    required String beaconId,
    required String userId,
  }) async {
    final cleanup = await deleteByIdDeferringCleanup(
      beaconId: beaconId,
      userId: userId,
    );
    await cleanup?.call();
    return true;
  }

  /// When joining an outer transaction, run the returned cleanup only after
  /// that transaction commits. A failed deletion throws.
  /// With [BeaconDeletionScope.requestDraft], only a Request draft is deleted; anything else
  /// is refused under the same row lock, so a concurrent publish cannot turn
  /// a discard into a deletion.
  Future<DraftFileCleanup?> deleteByIdDeferringCleanup({
    required String beaconId,
    required String userId,
    BeaconDeletionScope scope = BeaconDeletionScope.any,
  }) {
    Future<DraftFileCleanup?> mutate(
      AttentionTransaction? transaction,
    ) async {
      await _lockTerminationScope(beaconId);
      return _beaconRepository.runInBeaconStateTransaction(
        beaconId: beaconId,
        userId: userId,
        fn: (beacon) async {
          if (scope != BeaconDeletionScope.any) {
            BeaconKindPolicy.requireRequest(beacon);
          }
          final inScope = switch (scope) {
            BeaconDeletionScope.any => true,
            BeaconDeletionScope.requestDraft =>
              beacon.status == BeaconStatus.draft,
            BeaconDeletionScope.publishedRequest =>
              beacon.publishedAt != null &&
                  (beacon.status.isOpenFamily || beacon.isCancelled),
          };
          if (beacon.author.id != userId || !inScope) {
            throw EvaluationException(
              code: EvaluationExceptionCode.notEligible,
            );
          }

          if (beacon.status == BeaconStatus.draft) {
            final draftAttachments = beacon.kind == BeaconKind.post
                ? [
                    for (final row
                        in await _beaconRepository.postDraftAttachments(
                          beacon.id,
                        ))
                      row.upload,
                  ]
                : const <UploadedRoomAttachment>[];
            final imageIds = [
              for (final image in beacon.images) image.id,
              for (final attachment in draftAttachments) ?attachment.imageId,
            ];
            for (final imageId in imageIds) {
              await _imageObjectGc.enqueue(
                imageId: imageId,
                authorId: beacon.author.id,
              );
              await _imageRepository.deleteOwnedRow(
                imageId: imageId,
                authorId: beacon.author.id,
              );
            }
            final draftFiles = [
              for (final attachment in draftAttachments)
                ?attachment.storagePath,
              ...await _beaconRepository.copiedFactFileKeys(beacon.id),
            ];
            final thumbId = beacon.coverThumbImageId;
            if (thumbId != null && thumbId.isNotEmpty) {
              await _imageObjectGc.enqueue(
                imageId: thumbId,
                authorId: beacon.author.id,
              );
              await _imageRepository.deleteOwnedRow(
                imageId: thumbId,
                authorId: beacon.author.id,
              );
            }
            await _beaconRepository.deleteBeaconById(beacon.id, userId: userId);
            return () => _removeDraftFiles(draftFiles);
          }

          if (await _commitmentQueryCase.everHadCommitter(beacon.id)) {
            throw EvaluationException(
              code: EvaluationExceptionCode.beaconNotClosable,
              description: 'Cannot delete a request that ever had a committer',
            );
          }

          final verdict = validateBeaconStatusTransition(
            from: beacon.status,
            to: BeaconStatus.deleted,
            reason: BeaconStatusTransitionReason.deleted,
          );
          if (verdict.verdict != BeaconStatusTransitionVerdict.allowed) {
            throw EvaluationException(
              code: EvaluationExceptionCode.beaconNotClosable,
            );
          }

          final intent = transaction == null
              ? null
              : await _attentionIntents!.requestStatusChanged(
                  beaconId: beacon.id,
                  fromStatus: beacon.status.name,
                  toStatus: BeaconStatus.deleted.name,
                  actorUserId: userId,
                  sourceEventKey: 'request_status:${generateId('A')}',
                );
          await _lifecycleEffects.recordEligibleSourceTransition(
            sourceBeaconId: beacon.id,
            fromStatus: beacon.status,
            toStatus: BeaconStatus.deleted,
            occurredAt: DateTime.timestamp(),
            actorUserId: userId,
            reason: BeaconStatusTransitionReason.deleted,
          );
          await _beaconRepository.recordBeaconStatusTransition(
            beaconId: beacon.id,
            fromStatus: beacon.status,
            toStatus: BeaconStatus.deleted,
            reason: BeaconLifecycleChangeReason.deleted,
            actorId: userId,
          );
          await _planAttention?.onRequestStatusChanged(
            beaconId: beacon.id,
            actorId: userId,
          );
          if (intent != null) {
            await transaction!.record(intent);
          }
          return null;
        },
      );
    }

    return _attention!.runAction(
      actorUserId: userId,
      action: mutate,
    );
  }

  Future<void> _removeDraftFiles(List<String> draftFiles) async {
    for (final path in draftFiles) {
      try {
        await _remoteStorage?.removeObject(path);
      } catch (error, stackTrace) {
        // The draft is gone either way; a leftover object is only storage.
        logger.warning(
          'Draft attachment file $path not removed',
          error,
          stackTrace,
        );
      }
    }
  }

  /// Stage-expiry sweep (§3.3): locks each candidate's beacon, rechecks age
  /// and presence, enqueues GC, and deletes the owned image row. Never
  /// expires an attachment.
  Future<int> expireStaleStages({
    required DateTime now,
    int limit = 100,
  }) async {
    final olderThan = now.subtract(kBeaconStageExpiry);
    final candidates = await _beaconRepository.staleStages(
      olderThan: olderThan,
      limit: limit,
    );
    var expired = 0;
    for (final stage in candidates) {
      final handled = await _beaconRepository.runInBeaconStateTransaction(
        beaconId: stage.beaconId,
        userId: stage.authorId,
        fn: (locked) async {
          final snapshot = await _beaconRepository.getMediaSnapshot(
            stage.beaconId,
          );
          if (!snapshot.stagedImageIds.contains(stage.imageId)) return false;
          await _beaconRepository.deleteStage(imageId: stage.imageId);
          await _imageObjectGc.enqueue(
            imageId: stage.imageId,
            authorId: stage.authorId,
          );
          await _imageRepository.deleteOwnedRow(
            imageId: stage.imageId,
            authorId: stage.authorId,
          );
          return true;
        },
      );
      if (handled) expired++;
    }
    return expired;
  }
}
