import 'dart:typed_data';

import '../entity/person_subject.dart';

/// Publishes related writes in the same transaction as the avatar reference.
/// The retry key scopes the content-addressed upload to one logical write.
typedef PrivateAvatarPublication = ({
  String retryKey,
  Future<void> Function() commit,
});

abstract interface class PrivateAvatarRepositoryPort {
  Future<void> put({
    required String ownerId,
    required PersonSubject subject,
    required Stream<Uint8List> bytes,
    PrivateAvatarPublication? publication,
  });

  /// Whether this call removed an existing private photo.
  Future<bool> remove({
    required String ownerId,
    required PersonSubject subject,
  });

  Future<Uint8List> get({
    required String viewerId,
    required String objectKey,
  });
}
