import '../exception.dart';
import '../port/agent_activity_port.dart';
import '../port/owner_graph_transaction_port.dart';
import '../port/people_tags_repository_port.dart';
import 'beacon_case.dart';
import 'constellation_layout_snapshot_case.dart';
import 'forward_case.dart';
import 'people_tags_case.dart';
import 'user_trust_edge_case.dart';

final class AgentOperationUndoCase {
  const AgentOperationUndoCase(
    this._activity,
    this._owners,
    this._layouts,
    this._tags,
    this._scopedTags,
    this._beacons,
    this._forwards,
    this._trust,
  );

  final AgentActivityPort _activity;
  final OwnerGraphTransactionPort _owners;
  final ConstellationLayoutSnapshotCase _layouts;
  final PeopleTagsCase _tags;
  final ScopedPeopleTagsRepositoryPort _scopedTags;
  final BeaconCase _beacons;
  final ForwardCase _forwards;
  final UserTrustEdgeCase _trust;

  // Layout restore requires repeatable read. The operation lock, domain
  // mutation and receipt must all commit together, including for batch shares.
  Future<bool> undo(
    String owner,
    String id, {
    bool confirmTrustLoss = false,
  }) async {
    final cleanup = await _owners.runRepeatableRead(
      owner,
      owner,
      (_) async {
        final item = await _activity.lock(owner, id);
        if (item == null) throw IdNotFoundException(id: id);
        if (item.undone) return null;
        DraftFileCleanup? draftCleanup;
        final clientOpId = 'undo_$id';
        switch (item.undo) {
          case RestoreLayout(:final snapshotId):
            await _layouts.restore(
              viewerId: owner,
              snapshotId: snapshotId,
              clientOpId: clientOpId,
            );
          case RestoreTags(:final handle):
            await _tags.restoreByHandle(
              repository: _scopedTags,
              ownerId: owner,
              handle: handle,
              clientOpId: clientOpId,
            );
          case DeleteDraft(:final beaconId):
            draftCleanup = await _beacons.deleteByIdDeferringCleanup(
              beaconId: beaconId,
              userId: owner,
            );
          case CancelShare(:final count):
            final targets = await _activity.withdrawShare(owner, id);
            if (targets.pending + targets.edges.length != count) {
              throw IdWrongException(id: id);
            }
            for (final edge in targets.edges) {
              final ok = edge.created
                  ? await _forwards.cancelForward(
                      edgeId: edge.id,
                      senderId: owner,
                    )
                  : await _forwards.revokePreapproval(
                      edgeId: edge.id,
                      senderId: owner,
                    );
              if (!ok) throw IdWrongException(id: id);
            }
          case Disconnect(:final personId):
            await _trust.setUserVote(
              subjectUserId: owner,
              objectUserId: personId,
              amount: 0,
              confirmTrustLoss: confirmTrustLoss,
            );
          case null:
            throw IdWrongException(id: id);
        }
        await _activity.markUndone(id);
        return draftCleanup;
      },
    );
    await cleanup?.call();
    return true;
  }
}
