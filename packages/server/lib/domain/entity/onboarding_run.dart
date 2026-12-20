/// An assistant's onboarding plan for a few selected people, resumed under
/// an owner-scoped run key long after any operation replay has expired.
library;

/// The run's steps in the order they are taken for every item.
enum OnboardingStep { person, invite, tags, note, post, arrange }

sealed class OnboardingTarget {
  const OnboardingTarget();
}

/// A person the owner can already see on their Field or has saved.
final class OnboardingKnownPerson extends OnboardingTarget {
  const OnboardingKnownPerson(this.id);
  final String id;
}

/// A private person the run creates. An email is checked first under the
/// owner's daily contact-check limit and kept as the person's contact detail.
final class OnboardingNewPerson extends OnboardingTarget {
  const OnboardingNewPerson(this.name, {this.email});
  final String name;
  final String? email;
}

/// What the assistant knows about the draft it made with its own connector.
/// Tentura keeps none of it; only an unknown outcome changes the report.
enum OnboardingExternalOutcome { created, unknown, none }

final class OnboardingItemPlan {
  const OnboardingItemPlan({
    required this.itemKey,
    required this.target,
    this.invite = false,
    this.tags = const [],
    this.note,
    this.external,
  });

  final String itemKey;
  final OnboardingTarget target;
  final bool invite;
  final List<String> tags;
  final String? note;
  final OnboardingExternalOutcome? external;
}

final class OnboardingPlan {
  const OnboardingPlan({
    required this.runKey,
    required this.items,
    required this.limit,
    this.postBody,
    this.arrange = false,
    this.since,
    this.offset = 0,
  });

  final String runKey;
  final List<OnboardingItemPlan> items;
  final String? postBody;
  final bool arrange;

  /// A previous report's revision: report only items changed after it.
  final int? since;
  final int offset;
  final int limit;
}

enum OnboardingStatus { done, pending, changed, conflict, unavailable }

enum OnboardingPersonState { privatePerson, account, joining, merged }

/// Why an item needs the user before the assistant goes on.
enum OnboardingIntervention {
  confirmationRequired,
  conflict,
  personUnavailable,
  checkExternalDraft,
}

/// Existing MCP reason codes an item can be refused with.
abstract final class OnboardingCode {
  static const capReached = 'cap_reached';
  static const rateLimited = 'rate_limited';
  static const operationInProgress = 'operation_in_progress';
  static const tagLimitReached = 'tag_limit_reached';
  static const all = [
    capReached,
    rateLimited,
    operationInProgress,
    tagLimitReached,
  ];
}

typedef OnboardingRefusal = ({String code, int? retryAfterSeconds});

final class OnboardingItemReport {
  const OnboardingItemReport({
    required this.itemKey,
    required this.status,
    this.personId,
    this.personState,
    this.inviteCode,
    this.tagIds = const [],
    this.note = false,
    this.performed = const [],
    this.refusal,
    this.intervention,
    this.reason,
  });

  final String itemKey;
  final OnboardingStatus status;
  final String? personId;
  final OnboardingPersonState? personState;
  final String? inviteCode;
  final List<String> tagIds;
  final bool note;
  final List<OnboardingStep> performed;
  final OnboardingRefusal? refusal;
  final OnboardingIntervention? intervention;
  final String? reason;
}

/// The run's private Post draft. Its status reuses the item statuses, except
/// that an untouched draft reads `draft`.
final class OnboardingPostReport {
  const OnboardingPostReport({
    required this.status,
    this.postId,
    this.performed = false,
    this.refusal,
    this.intervention,
    this.reason,
  });

  final String status;
  final String? postId;
  final bool performed;
  final OnboardingRefusal? refusal;
  final OnboardingIntervention? intervention;
  final String? reason;
}

final class OnboardingReport {
  const OnboardingReport({
    required this.revision,
    required this.items,
    this.unchanged = 0,
    this.nextOffset,
    this.post,
  });

  final int revision;
  final List<OnboardingItemReport> items;
  final int unchanged;
  final int? nextOffset;
  final OnboardingPostReport? post;
}
