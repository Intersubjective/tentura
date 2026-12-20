import 'package:tentura_server/domain/entity/person_tag.dart';

import 'owner_graph_transaction_port.dart';

/// An owner's private people tags (m0261). Every mutation is one transaction
/// and idempotent by `(ownerId, clientOpId)`: a repeat with the same
/// the fingerprint returns the stored result, a different one throws
/// opIdReused.
abstract interface class PeopleTagsRepositoryPort {
  Future<List<PersonTag>> list(String ownerId);

  /// [color] defaults to the number of own tags modulo 8. [fromAutoKind]
  /// pre-fills the tag with the people that automatic tag has now (source 2);
  /// [fromBeaconId] with the other members of that Request (source 3), never
  /// a Post. Blocked people are skipped. A source the owner may not copy
  /// throws invalidTag; one over 1000 people throws memberLimitReached and
  /// creates nothing.
  Future<PersonTag> create({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String name,
    required String glyph,
    int? color,
    int? fromAutoKind,
    String? fromBeaconId,
  });

  Future<PersonTag> update({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String id,
    String? name,
    String? glyph,
    int? color,
    int? ord,
  });

  Future<PersonTagSnapshot> delete({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String id,
  });

  /// Recreates the snapshot's tag with the same id.
  Future<PersonTag> restore({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required PersonTagSnapshot snapshot,
  });

  /// Applies [ops] in order in one transaction. Adding someone a block hides
  /// is skipped without a trace. Phantom targets must be owned and active,
  /// and can only be added manually. Throws tagNotFound for someone else's
  /// tag, invalidTag for an invalid target or phantom source, and
  /// memberLimitReached when a tag would end over 1000 members.
  Future<void> applyMembers({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required List<PersonTagMemberOp> ops,
  });

  /// Every own tag with its members, omitting blocked people and merged phantoms.
  Future<List<PersonTagMembers>> memberships(String ownerId);

  /// Ids of the owner's tags that [personId] is in, in tag order.
  Future<List<String>> tagIdsOf(String ownerId, String personId);

  /// Automatic tags present in the owner's facts, with their counts and
  /// filter switch (default per kind when never toggled).
  Future<List<PersonAutoTagSummary>> autoTags(String ownerId);

  /// Stores the filter switch for [kind], returns the kind's summary.
  Future<PersonAutoTagSummary> setAutoTagPref({
    required String ownerId,
    required int kind,
    required bool showInFilters,
  });

  /// Peer ids carrying automatic tag [kind] for the owner.
  Future<List<String>> autoTagMembers(String ownerId, int kind);

  /// Automatic tags [personId] carries for the owner.
  Future<List<PersonAutoTagOf>> autoTagsOf(String ownerId, String personId);

  /// "Tag them?" frequency state; a person who never answered can be asked.
  Future<PersonTagSuggestionState> suggestionState(String ownerId);

  /// Applies one answer ([outcome] is `accepted`, `skipped`, `disabled` or
  /// `enabled`): the third consecutive skip silences suggestions for 30 days.
  Future<PersonTagSuggestionState> recordSuggestion({
    required String ownerId,
    required String clientOpId,
    required String fingerprint,
    required String outcome,
  });
}

typedef AppliedTagIds = ({List<String> created, List<String> affected});

abstract interface class ScopedPeopleTagsRepositoryPort
    implements PeopleTagsRepositoryPort {
  /// Captures the old state and completes the caller's write in one owner
  /// transaction. [write] returns the newly created and affected tag IDs.
  Future<T> withApplyUndo<T>({
    required String ownerId,
    required Set<String> existingIds,
    required Future<AppliedTagIds> Function() write,
    required Future<T> Function(String handle, AppliedTagIds ids) complete,
  });

  Future<PersonTag> restoreApply({
    required String ownerId,
    required String handle,
    required String clientOpId,
    required String fingerprint,
  });

  Future<void> requireOwnedTags(String ownerId, Iterable<String> ids);

  /// Adds newly imported people to their requested tags in the same
  /// transaction that created them and, with [importedTag], to the owner's
  /// Imported tag.
  Future<void> addImportedPhantoms(
    OwnerGraphScope scope, {
    required String ownerId,
    required Map<String, List<String>> tagsByPhantom,
    bool importedTag = true,
  });
}
