import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:tentura/domain/entity/profile.dart';

part 'feedback_prompt.freezed.dart';

/// Somebody the account worked with on the Request of a [FeedbackPrompt], and
/// whether it has written about them for that Request.
typedef FeedbackCollaborator = ({Profile person, bool submitted});

/// The optional card after a Request (internally: Beacon) was finalized: whom
/// of its participants the account may write about.
@freezed
abstract class FeedbackPrompt with _$FeedbackPrompt {
  const factory FeedbackPrompt({
    required String cardId,
    required String requestId,
    required String requestTitle,

    /// Only those who can see the account and whom it can see.
    required List<FeedbackCollaborator> collaborators,
  }) = _FeedbackPrompt;

  const FeedbackPrompt._();

  bool get hasProgress => collaborators.any((other) => other.submitted);
}
