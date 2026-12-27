import 'dart:async';

import 'package:injectable/injectable.dart';

import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/quiet_forwards.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/quiet_forwards_repository_port.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';

import '../gql/_g/quiet_forwards.data.gql.dart';
import '../gql/_g/quiet_forwards.req.gql.dart';

@LazySingleton(
  as: QuietForwardsRepositoryPort,
  env: [Environment.dev, Environment.prod],
)
class QuietForwardsRepository implements QuietForwardsRepositoryPort {
  QuietForwardsRepository(
    this._remoteApiService,
    RealtimeSyncPort realtimeSync,
  ) {
    _hints = realtimeSync.entityChanges
        .where((change) => change.kind == RealtimeEntityKind.contact)
        .listen((_) => _changes.add(null));
  }

  static const _label = 'QuietForwards';

  final RemoteRequestClient _remoteApiService;

  final _changes = StreamController<void>.broadcast();

  late final StreamSubscription<RealtimeEntityChange> _hints;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  @disposeMethod
  Future<void> dispose() async {
    await _hints.cancel();
    await _changes.close();
  }

  @override
  Future<QuietForwards> fetchQuietForwards() => _remoteApiService
      .request(GSilencedForwardsReq())
      .firstLinkResponse(label: _label)
      .then((r) {
        final state = r.dataOrThrow(label: _label).silencedForwards;
        return (
          offers: [
            for (final offer in state.offers)
              (
                id: offer.id,
                senderId: offer.senderId,
                kind: BeaconKind.fromValue(offer.kind),
              ),
          ],
          quiets: state.silenced.map(_quiet).toList(),
        );
      });

  @override
  Future<ActiveQuiet?> acceptOffer({required String offerId}) =>
      _remoteApiService
          .request(
            GSilencedForwardsAcceptOfferReq((r) => r..vars.offerId = offerId),
          )
          .firstLinkResponse(label: _label)
          .then((r) {
            final quiet = r
                .dataOrThrow(label: _label)
                .silencedForwardsAcceptOffer
                .silenced;
            return quiet == null ? null : _quiet(quiet);
          });

  @override
  Future<bool> declineOffer({required String offerId}) => _remoteApiService
      .request(GSilencedForwardsDeclineOfferReq((r) => r..vars.offerId = offerId))
      .firstLinkResponse(label: _label)
      .then(
        (r) => r.dataOrThrow(label: _label).silencedForwardsDeclineOffer.applied,
      );

  @override
  Future<String?> quietSender({required String senderId}) => _remoteApiService
      .request(GSilencedForwardsSilenceSenderReq((r) => r..vars.senderId = senderId))
      .firstLinkResponse(label: _label)
      .then(
        (r) => r.dataOrThrow(label: _label).silencedForwardsSilenceSender.changeId,
      );

  @override
  Future<bool> undoQuietSender({required String changeId}) => _remoteApiService
      .request(
        GSilencedForwardsUndoSilenceSenderReq((r) => r..vars.changeId = changeId),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) =>
            r.dataOrThrow(label: _label).silencedForwardsUndoSilenceSender.applied,
      );

  @override
  Future<void> showAsUsual({required String senderId}) => _remoteApiService
      .request(GSilencedForwardsShowAsUsualReq((r) => r..vars.senderId = senderId))
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label));

  static ActiveQuiet _quiet(GQuietModel quiet) => (
    senderId: quiet.senderId,
    kind: switch (quiet.kind) {
      null => null,
      final kind => BeaconKind.fromValue(kind),
    },
    source: QuietSource.values.byName(quiet.source),
    endsAt: quiet.endsAt,
  );
}
