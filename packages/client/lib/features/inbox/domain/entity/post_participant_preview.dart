import 'package:flutter/foundation.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';

/// One admitted peer shown in a Post conversations row avatar stack.
@immutable
final class PostParticipantPreview {
  const PostParticipantPreview({
    required this.id,
    required this.displayName,
    this.avatar = '',
  });

  final String id;
  final String displayName;

  /// Full avatar URL from the MyPosts previewParticipants GraphQL field.
  final String avatar;

  Profile toProfile() => Profile(
    id: id,
    displayName: displayName,
    image: uploadedImageOf(avatar, authorId: id),
  );
}

/// The image of [authorId] behind a full [url] of the server; null for the
/// avatar placeholder and for anything that names no image.
ImageEntity? uploadedImageOf(String url, {required String authorId}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty || trimmed == kAvatarPlaceholderUrl) return null;
  final segments = Uri.tryParse(trimmed)?.pathSegments ?? const [];
  if (segments.length < 2) return null;
  final file = segments.last;
  final dot = file.lastIndexOf('.');
  final imageId = dot > 0 ? file.substring(0, dot) : file;
  return imageId.isEmpty ? null : ImageEntity(id: imageId, authorId: authorId);
}
