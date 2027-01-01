import 'dart:async';

import 'package:injectable/injectable.dart';

import 'package:tentura/data/gql/_g/user_model.data.gql.dart';
import 'package:tentura/data/model/user_model.dart';
import 'package:tentura/data/repository/fetch_by_id_batches.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';

import '../model/beacon_model_with_help_offer_users.dart';
import '../../domain/entity/my_work_last_event.dart';
import '../../domain/entity/my_work_fetch_types.dart';
import '../gql/_g/my_work_fetch.data.gql.dart';
import '../gql/_g/my_work_fetch.req.gql.dart';
import '../gql/_g/my_work_last_activity_event.req.gql.dart';

export '../../domain/entity/my_work_fetch_types.dart'
    show MyWorkArchivedResult, MyWorkHelpOfferedRow, MyWorkInitResult;

@Singleton(env: [Environment.dev, Environment.prod])
class MyWorkRepository {
  MyWorkRepository(this._remoteApiService);

  final RemoteApiService _remoteApiService;

  static const _kNetworkTimeout = Duration(seconds: 60);

  Future<MyWorkInitResult> fetchInit({
    required String userId,
    List<String> obligationBeaconIds = const [],
    Set<String> hiddenRequestIds = const {},
  }) async {
    final r = await _remoteApiService
        .request(
          GMyWorkInitReq(
            (b) => b
              ..vars.userId = userId
              ..vars.obligationBeaconIds.replace(obligationBeaconIds),
          ),
        )
        .timeout(_kNetworkTimeout)
        .firstLinkResponse(label: _label);
    final d = r.dataOrThrow(label: _label);
    return (
      authoredNonArchived: d.authoredNonArchived
          .map((e) => BeaconModelWithHelpOfferUsers(e).toEntity())
          .toList(),
      helpOfferedNonArchived: d.helpOfferedNonArchived
          .map(_mapInitHelpOfferedRow)
          .toList(),
      obligationBeacons: d.obligationBeacons.map((e) {
        final beacon = BeaconModelWithHelpOfferUsers(e).toEntity();
        final viewerArchived = e.beacon_archiveds.isNotEmpty;
        return (beacon: beacon, viewerArchived: viewerArchived);
      }).toList(),
      archivedCountHint: d.archivedIdHints
          .where((row) => !hiddenRequestIds.contains(row.beacon_id))
          .length,
    );
  }

  Future<Map<String, MyWorkLastEvent?>> fetchLastActivityEventsByBeaconId(
    List<String> beaconIds,
  ) => fetchByIdBatches(beaconIds, _fetchLastActivityEventsBatch);

  Future<Map<String, MyWorkLastEvent?>> _fetchLastActivityEventsBatch(
    List<String> beaconIds,
  ) async {
    final r = await _remoteApiService
        .request(
          GMyWorkLastActivityEventReq(
            (b) => b.vars.beaconIds.replace(beaconIds),
          ),
        )
        .timeout(_kNetworkTimeout)
        .firstLinkResponse(label: _label);
    final rows =
        r.dataOrThrow(label: _label).myWorkLastActivityEvent?.toList() ??
        const [];
    final out = <String, MyWorkLastEvent?>{};
    for (final row in rows) {
      final eventId = row.id;
      final eventType = row.type;
      final createdAtRaw = row.createdAt;
      if (eventId == null ||
          eventType == null ||
          createdAtRaw == null ||
          createdAtRaw.isEmpty) {
        out[row.beaconId] = null;
        continue;
      }
      final actorId = row.actorId ?? '';
      final actor = Profile(
        id: actorId,
        displayName: row.actorTitle ?? '',
        contactName: actorId.isEmpty ? '' : contactNameOf(actorId),
        image: (row.actorImageId ?? '').isEmpty
            ? null
            : ImageEntity(id: row.actorImageId!),
      );
      out[row.beaconId] = MyWorkLastEvent(
        event: BeaconActivityEvent(
          id: eventId,
          beaconId: row.beaconId,
          visibility: 0,
          type: eventType,
          createdAt: DateTime.parse(createdAtRaw).toLocal(),
          actorId: actorId.isEmpty ? null : actorId,
          diffJson: row.diffJson,
        ),
        actor: actor,
      );
    }
    return out;
  }

  Future<MyWorkArchivedResult> fetchArchived({required String userId}) async {
    final r = await _remoteApiService
        .request(
          GMyWorkArchivedReq((b) => b..vars.userId = userId),
        )
        .timeout(_kNetworkTimeout)
        .firstLinkResponse(label: _label);
    final d = r.dataOrThrow(label: _label);
    return (
      authoredArchived: d.archivedRows
          .map((e) => BeaconModelWithHelpOfferUsers(e.beacon).toEntity())
          .toList(),
      helpOfferedArchived: d.helpOfferedArchived
          .map(_mapArchivedHelpOfferedRow)
          .toList(),
    );
  }

  static MyWorkHelpOfferedRow _mapInitHelpOfferedRow(
    GMyWorkInitData_helpOfferedNonArchived e,
  ) {
    final b = e.beacon;
    final beacon = BeaconModelWithHelpOfferUsers(b).toEntity();
    final forwarders = b.forward_edges
        .map((fe) => UserModel(fe.sender).toEntity())
        .toList();
    return (
      beacon: beacon,
      offerHelpMessage: e.message,
      authorResponseType: CoordinationResponseType.tryFromInt(
        e.coordination?.response_type,
      ),
      stakeState: CommitmentStakeState.fromInt(e.stake_state),
      forwarderSenders: forwarders,
      helpOfferRowUpdatedAt: e.updated_at,
      authorCoordinationUpdatedAt: e.coordination?.updated_at,
      coordinationAuthor: _coordinationAuthor(
        e.coordination?.author,
        e.coordination?.author_user_id,
      ),
    );
  }

  static MyWorkHelpOfferedRow _mapArchivedHelpOfferedRow(
    GMyWorkArchivedData_helpOfferedArchived e,
  ) {
    final b = e.beacon;
    final beacon = BeaconModelWithHelpOfferUsers(b).toEntity();
    final forwarders = b.forward_edges
        .map((fe) => UserModel(fe.sender).toEntity())
        .toList();
    return (
      beacon: beacon,
      offerHelpMessage: e.message,
      authorResponseType: CoordinationResponseType.tryFromInt(
        e.coordination?.response_type,
      ),
      stakeState: CommitmentStakeState.fromInt(e.stake_state),
      forwarderSenders: forwarders,
      helpOfferRowUpdatedAt: e.updated_at,
      authorCoordinationUpdatedAt: e.coordination?.updated_at,
      coordinationAuthor: _coordinationAuthor(
        e.coordination?.author,
        e.coordination?.author_user_id,
      ),
    );
  }

  /// #507: who accepted (author or steward); only the id when the profile
  /// did not come back.
  static Profile? _coordinationAuthor(GUserModel? author, String? authorId) {
    if (author != null) return UserModel(author).toEntity();
    final id = authorId?.trim() ?? '';
    return id.isEmpty ? null : Profile(id: id);
  }

  static const _label = 'MyWork';
}
