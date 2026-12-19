import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';

import '_use_case_base.dart';

/// Person-profile context shared between the viewer and a peer.
@Injectable(order: 2)
final class PersonContextCase extends UseCaseBase {
  PersonContextCase(
    this._personVisibility, {
    required super.env,
    required super.logger,
  });

  final PersonVisibilityRepositoryPort _personVisibility;

  /// Active requests shared by [viewerId] and [peerId].
  Future<List<SharedContext>> sharedContexts({
    required String viewerId,
    required String peerId,
  }) => _personVisibility.sharedContexts(viewerId: viewerId, peerId: peerId);

  Future<Map<String, List<SharedContext>>> sharedContextsBatch({
    required String viewerId,
    required List<String> peerIds,
  }) => _personVisibility.sharedContextsBatch(
    viewerId: viewerId,
    peerIds: peerIds,
  );

  /// A forwarding decision, not a discovery rule. The caller supplies the
  /// viewer's ordinary map access for readable but unreachable contacts.
  Future<
    ({
      bool reachable,
      bool mutual,
      List<String> requests,
      List<String> connections,
    })?
  >
  explainReachability({
    required String viewerId,
    required String peerId,
    required String context,
    required bool onMap,
  }) async {
    final peers = [peerId];
    final visible = await _personVisibility.personVisiblePeerIds(
      viewerId: viewerId,
      peerIds: peers,
      context: context,
    );
    if (!visible.contains(peerId)) {
      if (!onMap &&
          !await _personVisibility.blockedByViewer(
            viewerId: viewerId,
            peerId: peerId,
          )) {
        return null;
      }
      return (
        reachable: false,
        mutual: false,
        requests: const <String>[],
        connections: const <String>[],
      );
    }
    final mutual = await _personVisibility.mutuallyVisiblePeerIds(
      viewerId: viewerId,
      peerIds: peers,
      context: context,
    );
    final shared = await sharedContexts(viewerId: viewerId, peerId: peerId);
    return (
      reachable: true,
      mutual: mutual.contains(peerId),
      requests: [for (final request in shared) request.beaconId],
      connections: await _personVisibility.mutualConnectionIds(
        viewerId: viewerId,
        peerId: peerId,
      ),
    );
  }
}
