import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/profile_relationship_reconcile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../port/person_shared_context_port.dart';

typedef ProfileViewSnapshot = ({
  Profile profile,
  List<PersonSharedContext> sharedContexts,
});

/// Owns the authoritative public-profile projection.
@injectable
final class ProfileViewCase extends UseCaseBase {
  ProfileViewCase(
    this._profiles,
    this._likes,
    this._contacts,
    this._realtime,
    this._sharedContexts, {
    required super.env,
    required super.logger,
  });

  final ProfileRepositoryPort _profiles;
  final LikeRemoteRepository _likes;
  final ContactsCase _contacts;
  final RealtimeSyncCase _realtime;
  final PersonSharedContextPort _sharedContexts;

  Stream<void> projectionChanges(String profileId) => MergeStream<void>([
    _realtime
        .changesForAggregate(
          kinds: const {
            RealtimeEntityKind.profile,
          },
          aggregateId: profileId,
        )
        .map((_) {}),
    // Relationship statement triggers intentionally coalesce many changed
    // endpoints into one bounded envelope. Delivery is already recipient
    // authorized, so any delivered relationship hint can affect this view.
    _realtime.changesFor(const {RealtimeEntityKind.relationship}).map((_) {}),
    // A block by this person, or by this account from another session, has
    // no local BlockCase event; refetch on the server's marker (B056 review).
    _realtime.blockMarkers.map((_) {}),
    _realtime.catchUps.map((_) {}),
    _contacts.changes,
  ]);

  Future<ProfileViewSnapshot> load(String profileId) async {
    final profile = await _profiles.fetchById(profileId);
    var sharedContexts = <PersonSharedContext>[];
    try {
      sharedContexts = await _sharedContexts.fetchSharedContexts(
        profileId,
      );
    } on Object catch (error, stackTrace) {
      logger.fine(
        'ProfileViewCase.load: fetchSharedContexts failed, '
        'falling back to empty',
        error,
        stackTrace,
      );
      // Non-critical: co-participant bond line is best-effort enhancement.
    }
    return (
      profile: applyContactOverlay(profile),
      sharedContexts: sharedContexts,
    );
  }

  /// The server profile alone, with the local contact name applied.
  Future<Profile> fetchProfile(String profileId) async =>
      applyContactOverlay(await _profiles.fetchById(profileId));

  Profile applyContactOverlay(Profile profile) =>
      switch (_contacts.nameOf(profile.id)) {
        final name? when name.isNotEmpty => profile.copyWith(contactName: name),
        _ => profile.copyWith(contactName: ''),
      };

  Future<Profile> addFriend(Profile profile) =>
      _setRelationship(profile, amount: 1);

  Future<Profile> removeFriend(
    Profile profile, {
    bool confirmTrustLoss = false,
  }) =>
      _setRelationship(profile, amount: 0, confirmTrustLoss: confirmTrustLoss);

  Future<Profile> _setRelationship(
    Profile profile, {
    required int amount,
    bool confirmTrustLoss = false,
  }) async {
    await _likes.setLike(
      profile,
      amount: amount,
      confirmTrustLoss: confirmTrustLoss,
    );
    final refetched = await _profiles.fetchById(profile.id);
    return applyContactOverlay(
      reconcileAfterViewerTrustWrite(
        before: profile,
        fetched: refetched,
        myVote: amount,
      ),
    );
  }
}
