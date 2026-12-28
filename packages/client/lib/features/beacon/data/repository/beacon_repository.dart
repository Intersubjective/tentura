import 'dart:async';
import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

import 'package:tentura/consts.dart';
import 'package:tentura_root/domain/deadline_date.dart';
import 'package:tentura/data/gql/_g/schema.schema.gql.dart';
import 'package:tentura/data/gql/tentura_v2_upload.dart';
import 'package:tentura/data/model/beacon_model.dart';
import 'package:tentura/data/model/user_model.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/beacon_write_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';

import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/beacon_plan/domain/entity/plan_fork_copy.dart';

import '../../domain/exception.dart';
import '../model/beacon_model_with_admitted_helpers.dart';
import '../gql/_g/beacon_add_image.req.gql.dart';
import '../gql/_g/beacon_create.req.gql.dart';
import '../gql/_g/beacon_forwarding_open.req.gql.dart';
import '../gql/_g/beacon_fork.req.gql.dart';
import '../gql/_g/beacon_fetch_by_id.req.gql.dart';
import '../gql/_g/beacon_admitted_helpers_roster.req.gql.dart';
import '../gql/_g/beacon_team_acquaintances.req.gql.dart';
import '../gql/_g/beacon_delete_by_id.req.gql.dart';
import '../gql/_g/beacon_remove_image.req.gql.dart';
import '../gql/_g/beacon_set_media.req.gql.dart';
import '../gql/_g/beacon_stage_image.req.gql.dart';
import '../gql/_g/beacon_update.req.gql.dart';
import '../gql/_g/beacon_update_draft.req.gql.dart';
import '../gql/_g/beacon_publish.req.gql.dart';
import '../gql/_g/post_update_draft.req.gql.dart';
import '../gql/_g/post_draft_attachment_add.req.gql.dart';
import '../gql/_g/post_draft_attachment_remove.req.gql.dart';
import '../gql/_g/beacons_fetch_by_user_id.req.gql.dart';
import '../gql/_g/beacons_forwardable_by_viewer.req.gql.dart';
import '../gql/_g/beacons_involved_with_author.req.gql.dart';

/// GraphQL `startAt`/`endAt` inputs must always carry an explicit UTC offset.
/// [DateTime.toIso8601String] omits any offset entirely for a non-UTC
/// (local) instance — the picker in `info_tab.dart` intentionally builds
/// local-midnight values — so every wire write must force UTC first, or the
/// server has no way to know what instant was meant (issue #112).
@visibleForTesting
String? scheduleDateTimeToIso(DateTime? dateTime) =>
    dateTime?.toUtc().toIso8601String();

@Singleton(env: [Environment.dev, Environment.prod])
class BeaconRepository implements BeaconWritePort {
  BeaconRepository(
    this._remoteApiService,
    RealtimeSyncPort realtimeSync,
  ) {
    _invalidationSub = realtimeSync.entityChanges
        .where((change) => change.kind == RealtimeEntityKind.beacon)
        .listen(
          (change) => _controller.add(
            RepositoryEventInvalidate(
              Beacon.empty.copyWith(id: change.aggregateId),
            ),
          ),
        );
  }

  final RemoteRequestClient _remoteApiService;

  late final StreamSubscription<RealtimeEntityChange> _invalidationSub;

  final _controller = StreamController<RepositoryEvent<Beacon>>.broadcast();

  Stream<RepositoryEvent<Beacon>> get changes => _controller.stream;

  /// Publishes an authoritative local mutation result to all open surfaces.
  void notifyUpdated(Beacon beacon) {
    _controller.add(RepositoryEventUpdate(beacon));
  }

  @disposeMethod
  Future<void> dispose() async {
    await _invalidationSub.cancel();
    await _controller.close();
  }

  //
  //
  Future<Iterable<Beacon>> fetchBeacons({
    required String profileId,
    required int offset,
    required List<int> lifecycleStates,
    int limit = kFetchWindowSize,
  }) async {
    final request = GBeaconsFetchByUserIdReq(
      (b) => b.vars
        ..user_id = profileId
        ..active_states.replace(lifecycleStates)
        ..offset = offset
        ..limit = limit,
    );
    return _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beacon)
        .then((v) => v.map((e) => (e as BeaconModel).toEntity()));
  }

  /// Other people's Requests that [viewerId] may forward, by the server's
  /// `viewer_can_forward`, most recently changed first.
  Future<Iterable<Beacon>> fetchForwardableBeacons({
    required String viewerId,
    required int limit,
  }) => _remoteApiService
      .request(
        GBeaconsForwardableByViewerReq(
          (b) => b.vars
            ..viewer_id = viewerId
            ..limit = limit,
        ),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beacon)
      .then((v) => v.map((e) => (e as BeaconModel).toEntity()));

  /// Beacons authored by [authorId] that were ever forwarded to [viewerId]
  /// (profile "beacons I'm involved in" entry point).
  Future<Iterable<Beacon>> fetchInvolvedBeacons({
    required String authorId,
    required String viewerId,
    required int offset,
    int limit = kFetchWindowSize,
  }) async {
    final request = GBeaconsInvolvedWithAuthorReq(
      (b) => b.vars
        ..user_id = authorId
        ..viewer_id = viewerId
        ..offset = offset
        ..limit = limit,
    );
    return _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beacon)
        .then((v) => v.map((e) => (e as BeaconModel).toEntity()));
  }

  //
  //
  @override
  Future<Beacon> fetchBeaconById(String id) => _remoteApiService
      .request(GBeaconFetchByIdReq((b) => b.vars.id = id))
      .firstLinkResponse(label: _label)
      .then((response) {
        final data = response.dataOrThrow(label: _label);
        if (data.beacon_by_pk
            case final BeaconModelWithAdmittedHelpers beacon) {
          return beacon.toEntity();
        }
        final author = data
            .blocked_request_author
            .firstOrNull
            ?.blocked_request_author_name;
        if (author != null && author.isNotEmpty) {
          throw BlockedRequestFetchException(author);
        }
        throw BeaconFetchException(id);
      });

  /// Full admitted-helper roster (no preview limit) for the People tab.
  Future<List<Profile>> fetchAdmittedHelpers(String id) => _remoteApiService
      .request(GBeaconAdmittedHelpersRosterReq((b) => b.vars.id = id))
      .firstLinkResponse(label: _label)
      .then((r) {
        final beacon = r.dataOrThrow(label: _label).beacon_by_pk;
        if (beacon == null) return const <Profile>[];
        return [
          for (final row in beacon.admitted_helpers)
            (row.user as UserModel).toEntity(),
        ];
      });

  /// Admitted helpers the viewer knows: trusts them, or has shared a past
  /// Request with them (`shares_episode_with_viewer`). Blocked users never
  /// come back: the `user` select filter hides them.
  Future<Set<String>> fetchTeamAcquaintanceIds(String id) => _remoteApiService
      .request(GBeaconTeamAcquaintancesReq((b) => b.vars.id = id))
      .firstLinkResponse(label: _label)
      .then((r) {
        final beacon = r.dataOrThrow(label: _label).beacon_by_pk;
        if (beacon == null) return const <String>{};
        return {
          for (final user in beacon.admitted_helpers.map((r) => r.user))
            if (user != null &&
                ((user.my_vote ?? 0) > 0 ||
                    (user.shares_episode_with_viewer ?? false)))
              user.id,
        };
      });

  /// `beaconFork` request; plan arguments only when [copyPlan], fact ids
  /// only when there are any.
  @visibleForTesting
  static GBeaconForkReq forkRequest(
    String sourceId, {
    bool copyPlan = false,
    List<PlanStepTime> planStepTimes = const [],
    List<String> factIds = const [],
  }) => GBeaconForkReq((b) {
    b.vars.id = sourceId;
    if (factIds.isNotEmpty) b.vars.factIds.replace(factIds);
    if (!copyPlan) return;
    b.vars
      ..copyPlan = true
      ..planStepTimes.replace([
        for (final t in planStepTimes)
          Gv2_PlanStepTimeInput(
            (i) => i
              ..sourceStepId = t.sourceStepId
              ..startAt = scheduleDateTimeToIso(t.startAt)
              ..endAt = scheduleDateTimeToIso(t.endAt),
          ),
      ]);
  });

  /// Server-side lineage fork → new DRAFT; refetch full beacon via Hasura.
  ///
  /// With [copyPlan] the server copies the source plan's live steps into the
  /// draft (no assignees) at [planStepTimes], which the client computed in
  /// the viewer's zone (plan §4.10, §5.11). The server copies nothing when
  /// the caller may not read the source plan. [factIds] are source facts
  /// the server copies into the draft (fact continuity §5.6).
  @override
  Future<Beacon> fork(
    String sourceId, {
    bool copyPlan = false,
    List<PlanStepTime> planStepTimes = const [],
    List<String> factIds = const [],
  }) async {
    final newId = await _remoteApiService
        .request(
          forkRequest(
            sourceId,
            copyPlan: copyPlan,
            planStepTimes: planStepTimes,
            factIds: factIds,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconFork.id);
    return fetchBeaconById(newId);
  }

  //
  //
  /// Field-only create. Media is published separately via [stageImage] and
  /// [setMedia]; the legacy multipart `image` argument is never used.
  @override
  Future<Beacon> create(Beacon beacon, {bool draft = false}) async {
    final request = GBeaconCreateReq((b) {
      b.vars
        // A Post has no title: the server derives its heading from the root
        // message, so an empty one is not sent at all.
        ..title = beacon.kind == BeaconKind.post && beacon.title.isEmpty
            ? null
            : beacon.title
        ..kind = beacon.kind.value
        ..forwardPolicy = beacon.forwardPolicy.value
        // Post content is written with PostUpdateDraft after reserving its id.
        ..description = beacon.kind == BeaconKind.post
            ? null
            : beacon.description
        ..context = beacon.context.isEmpty ? null : beacon.context
        ..tags = beacon.tags.isEmpty ? null : beacon.tags.join(',')
        ..startAt = scheduleDateTimeToIso(beacon.startAt)
        ..endAt = scheduleDateTimeToIso(beacon.endAt)
        ..deadlineDate = switch (beacon.deadlineDate) {
          final date? => calendarDateToWire(date),
          null => null,
        }
        ..coordinates = beacon.coordinates == null
            ? null
            : (Gv2_CoordinatesBuilder()
                ..lat = beacon.coordinates!.lat
                ..long = beacon.coordinates!.long)
        ..image = null
        ..heroIconId = beacon.heroIcon?.name
        ..heroColorId = beacon.heroColor?.name
        ..addressLabel = beacon.addressLabel
        ..draft = draft
        ..isDiscoverable = beacon.isDiscoverable
        ..clientOpId = beacon.clientOpId;
    });
    final beaconId = await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconCreate.id);

    final beaconNew = await fetchBeaconById(beaconId);
    _controller.add(RepositoryEventCreate(beaconNew));
    return beaconNew;
  }

  ///
  /// Persists edits to a server draft beacon (lifecycle DRAFT).
  ///
  @override
  Future<Beacon> updateDraft(Beacon beacon) async {
    if (beacon.kind == BeaconKind.post) {
      await _remoteApiService
          .request(
            GPostUpdateDraftReq(
              (b) => b.vars
                ..id = beacon.id
                ..body = beacon.description
                ..heroIconId = beacon.heroIcon?.name
                ..heroColorId = beacon.heroColor?.name
                ..forwardPolicy = beacon.forwardPolicy.value
                ..lifetimeHours = beacon.postLifetimeHours,
            ),
          )
          .firstLinkResponse(label: 'PostUpdateDraft')
          .then(
            (r) => r.dataOrThrow(label: 'PostUpdateDraft').postUpdateDraft.id,
          );
      _controller.add(RepositoryEventUpdate(beacon));
      return beacon;
    }
    final request = GBeaconUpdateDraftReq((b) {
      b.vars
        ..id = beacon.id
        ..title = beacon.title
        ..description = beacon.description
        ..context = beacon.context.isEmpty ? null : beacon.context
        ..tags = beacon.tags.isEmpty ? null : beacon.tags.join(',')
        ..startAt = scheduleDateTimeToIso(beacon.startAt)
        ..endAt = scheduleDateTimeToIso(beacon.endAt)
        ..deadlineDate = switch (beacon.deadlineDate) {
          final date? => calendarDateToWire(date),
          null => null,
        }
        ..coordinates = beacon.coordinates == null
            ? null
            : (Gv2_CoordinatesBuilder()
                ..lat = beacon.coordinates!.lat
                ..long = beacon.coordinates!.long)
        ..heroIconId = beacon.heroIcon?.name
        ..heroColorId = beacon.heroColor?.name
        ..addressLabel = beacon.addressLabel
        ..isDiscoverable = beacon.isDiscoverable;
    });
    await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconUpdateDraft.id);
    final updated = await fetchBeaconById(beacon.id);
    _controller.add(RepositoryEventUpdate(updated));
    return updated;
  }

  ///
  /// Updates an open (published) beacon. Polling fields are not changed.
  ///
  @override
  Future<Beacon> update(Beacon beacon) async {
    final request = GBeaconUpdateReq((b) {
      b.vars
        ..id = beacon.id
        ..title = beacon.title
        ..description = beacon.description
        ..context = beacon.context.isEmpty ? null : beacon.context
        ..tags = beacon.tags.isEmpty ? null : beacon.tags.join(',')
        ..startAt = scheduleDateTimeToIso(beacon.startAt)
        ..endAt = scheduleDateTimeToIso(beacon.endAt)
        ..deadlineDate = switch (beacon.deadlineDate) {
          final date? => calendarDateToWire(date),
          null => null,
        }
        ..coordinates = beacon.coordinates == null
            ? null
            : (Gv2_CoordinatesBuilder()
                ..lat = beacon.coordinates!.lat
                ..long = beacon.coordinates!.long)
        ..heroIconId = beacon.heroIcon?.name
        ..heroColorId = beacon.heroColor?.name
        ..addressLabel = beacon.addressLabel
        ..isDiscoverable = beacon.isDiscoverable;
    });
    await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconUpdate.id);
    final updated = await fetchBeaconById(beacon.id);
    _controller.add(RepositoryEventUpdate(updated));
    return updated;
  }

  @override
  Future<String> addPostDraftAttachment(
    String beaconId,
    RoomPendingUpload upload,
  ) => _remoteApiService
      .request(
        GPostDraftAttachmentAddReq(
          (b) => b.vars
            ..draftBeaconId = beaconId
            ..upload = TenturaV2Upload.fromPending(upload),
        ),
      )
      .firstLinkResponse(label: 'PostDraftAttachmentAdd')
      .then(
        (r) => r
            .dataOrThrow(label: 'PostDraftAttachmentAdd')
            .postDraftAttachmentAdd,
      );

  @override
  Future<void> removePostDraftAttachment(
    String beaconId,
    String attachmentId,
  ) async {
    await _remoteApiService
        .request(
          GPostDraftAttachmentRemoveReq(
            (b) => b.vars
              ..draftBeaconId = beaconId
              ..attachmentId = attachmentId,
          ),
        )
        .firstLinkResponse(label: 'PostDraftAttachmentRemove')
        .then(
          (r) => r
              .dataOrThrow(label: 'PostDraftAttachmentRemove')
              .postDraftAttachmentRemove,
        );
  }

  ///
  /// Publishes a draft beacon (DRAFT -> OPEN).
  ///
  @override
  Future<void> publishDraft(String id) async {
    await _remoteApiService
        .request(GBeaconPublishReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconPublish.id);
    final updated = await fetchBeaconById(id);
    _controller.add(RepositoryEventUpdate(updated));
  }

  //
  //
  Future<void> addImage({
    required String beaconId,
    required ImageEntity image,
  }) async {
    if (image.imageBytes == null) return;
    final request = GBeaconAddImageReq((b) {
      b.vars
        ..id = beaconId
        ..image = TenturaV2Upload(
          filename: image.fileName,
          mimeType: image.mimeType,
          bytes: image.imageBytes!,
        );
    });
    await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconAddImage);
  }

  /// Stages an image that remains invisible until [setMedia].
  @override
  Future<String> stageImage({
    required String beaconId,
    required ImageEntity image,
  }) async {
    if (image.imageBytes == null) {
      throw ArgumentError.value(image, 'image', 'imageBytes required');
    }
    final request = GBeaconStageImageReq((b) {
      b.vars
        ..id = beaconId
        ..image = TenturaV2Upload(
          filename: image.fileName,
          mimeType: image.mimeType,
          bytes: image.imageBytes!,
        );
    });
    final staged = await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconStageImage);
    return staged.imageId;
  }

  /// Atomically publishes ordered attachments and cover preference.
  @override
  Future<Beacon> setMedia({
    required String beaconId,
    required List<String> imageIds,
    required String? coverImageId,
    required String? coverThumbImageId,
    required BeaconCoverSource coverSource,
  }) async {
    final request = GBeaconSetMediaReq((b) {
      b.vars
        ..id = beaconId
        ..imageIds.addAll(imageIds)
        ..coverImageId = coverImageId
        ..coverThumbImageId = coverThumbImageId
        ..coverSource = coverSource.wireValue;
    });
    await _remoteApiService
        .request(request)
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconSetMedia);
    final updated = await fetchBeaconById(beaconId);
    _controller.add(RepositoryEventUpdate(updated));
    return updated;
  }

  //
  //
  Future<void> removeImage({
    required String beaconId,
    required String imageId,
  }) async {
    final isOk = await _remoteApiService
        .request(
          GBeaconRemoveImageReq((b) {
            b.vars
              ..beaconId = beaconId
              ..imageId = imageId;
          }),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconRemoveImage);
    if (!isOk) {
      throw BeaconUpdateException(beaconId);
    }
  }

  //
  //
  @override
  Future<void> delete(String id) async {
    final isOk = await _remoteApiService
        .request(GBeaconDeleteByIdReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconDeleteById);
    if (isOk) {
      _controller.add(
        RepositoryEventDelete(Beacon.empty.copyWith(id: id)),
      );
    } else {
      throw BeaconDeleteException(id);
    }
  }

  /// One-way: lets any member forward a Post the author had closed.
  Future<void> openForwarding(String id) async {
    await _remoteApiService
        .request(GBeaconForwardingOpenReq((b) => b.vars.id = id))
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label));
    await refreshAndNotify(id);
  }

  /// Refetches [id] from the server and emits [RepositoryEventUpdate]
  /// so downstream listeners (e.g. MyWorkCubit) stay in sync.
  Future<void> refreshAndNotify(String id) async {
    final fresh = await fetchBeaconById(id);
    _controller.add(RepositoryEventUpdate(fresh));
  }

  static const _label = 'Beacon';
}
