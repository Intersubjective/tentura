import 'package:freezed_annotation/freezed_annotation.dart';

part 'phantom.freezed.dart';

enum PhantomPinState { pinned }

enum PhantomInviteState { none, live }

sealed class MapPlaceholder {
  String get id;
  String get displayName;
}

extension MapPlaceholderAvatar on MapPlaceholder {
  String? get privateAvatarObjectKey => switch (this) {
    Phantom(:final privateAvatarObjectKey) => privateAvatarObjectKey,
    SharedPhantom() => null,
  };
}

typedef PhantomRemovalRequest = ({String askerId, String askerDisplayName});
typedef SharedPhantomOwner = ({String id, String displayName});
typedef SharedPhantomHiddenEntry = ({
  String id,
  String displayName,
  String ownerDisplayName,
});

/// A shared entry only carries its display name and visible attribution.
@freezed
abstract class SharedPhantom with _$SharedPhantom implements MapPlaceholder {
  const factory SharedPhantom({
    required String id,
    required String displayName,
    required SharedPhantomOwner owner,
    required List<SharedPhantomOwner> additionalVisibleOwners,
    required int otherOwnerCount,
  }) = _SharedPhantom;
}

/// A private Field entry for someone who is not on Tentura yet.
@freezed
abstract class Phantom with _$Phantom implements MapPlaceholder {
  const factory Phantom({
    required String id,
    required String displayName,
    required bool hasPrivateAvatar,
    required List<String> ownTagIds,
    required PhantomInviteState inviteState,
    required DateTime createdAt,
    @Default([]) List<String> emails,
    @Default([]) List<String> phones,
    @Default(false) bool removalRequested,
    @Default([]) List<PhantomRemovalRequest> removalRequests,
    String? ownerId,
    String? pendingLinkUserId,
    DateTime? inviteCreatedAt,
    String? emoji,
    String? privateAvatarObjectKey,
    PhantomPinState? pinState,
  }) = _Phantom;
}
