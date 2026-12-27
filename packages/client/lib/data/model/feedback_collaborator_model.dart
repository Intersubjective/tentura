import 'package:tentura/domain/attention/entity/feedback_prompt.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';

/// The same person as the feed and the picker's own operation send them.
FeedbackCollaborator feedbackCollaborator({
  required String userId,
  required String displayName,
  required String? imageId,
  required bool submitted,
}) => (
  person: Profile(
    id: userId,
    displayName: displayName,
    image: imageId == null || imageId.isEmpty
        ? null
        : ImageEntity(id: imageId, authorId: userId),
  ),
  submitted: submitted,
);
