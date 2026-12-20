import 'package:meta/meta.dart';

/// Explicit picks for one composition. Only current eligibility gates delivery;
/// a refresh can never add someone to a previously picked tag.
@immutable
final class RecipientIntent {
  RecipientIntent(Set<String> eligible)
    : this._(Set.unmodifiable(eligible), const {}, const {}, const {});

  RecipientIntent._(
    this.eligible,
    this.manualAdded,
    this.manualRemoved,
    this.tagMembers,
  );

  final Set<String> eligible;
  final Set<String> manualAdded;
  final Set<String> manualRemoved;
  final Map<String, Set<String>> tagMembers;

  late final Set<String> selected = Set.unmodifiable(
    {
      ...manualAdded,
      for (final members in tagMembers.values) ...members,
    }.where((id) => eligible.contains(id) && !manualRemoved.contains(id)),
  );

  RecipientIntent withEligible(Set<String> ids) => RecipientIntent._(
    Set.unmodifiable(ids),
    manualAdded,
    manualRemoved,
    tagMembers,
  );

  RecipientIntent toggle(String id) => selected.contains(id)
      ? RecipientIntent._(
          eligible,
          Set.unmodifiable({...manualAdded}..remove(id)),
          Set.unmodifiable({...manualRemoved, id}),
          tagMembers,
        )
      : addManually(id);

  RecipientIntent addManually(String id) => RecipientIntent._(
    eligible,
    Set.unmodifiable({...manualAdded, id}),
    Set.unmodifiable({...manualRemoved}..remove(id)),
    tagMembers,
  );

  RecipientIntent addByTag(String tagId, Iterable<String> members) =>
      RecipientIntent._(
        eligible,
        manualAdded,
        manualRemoved,
        Map.unmodifiable({
          ...tagMembers,
          tagId: Set<String>.unmodifiable(members.where(eligible.contains)),
        }),
      );

  RecipientIntent removeByTag(String tagId) => RecipientIntent._(
    eligible,
    manualAdded,
    manualRemoved,
    Map.unmodifiable({...tagMembers}..remove(tagId)),
  );
}
