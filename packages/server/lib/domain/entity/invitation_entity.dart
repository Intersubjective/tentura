import 'package:clock/clock.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:tentura_server/utils/id.dart';

import 'user_entity.dart';

part 'invitation_entity.freezed.dart';

/// Direct registrations visible to the reader, with recorded edge times.
typedef InviteePage = ({int total, List<({String id, DateTime at})> items});

/// Owner-only projection for pending and accepted invitation pages.
typedef OwnerInvitation = ({
  String id,
  String? name,
  DateTime created,
  String? invitedId,
  DateTime? acceptedAt,
  String? phantomId,
});

@freezed
abstract class InvitationEntity with _$InvitationEntity {
  static String get newId => generateId('I');

  const factory InvitationEntity({
    required String id,
    required UserEntity issuer,
    required DateTime createdAt,
    required DateTime updatedAt,
    UserEntity? invited,
    String? beaconId,
    String? parentForwardEdgeId,
    String? phantomId,

    /// Issuer's private name for the invitee. Ordinary accepts and phantom
    /// merges use it for `user_contact`. Never expose it to the invitee.
    String? addresseeName,
  }) = _InvitationEntity;

  const InvitationEntity._();

  bool get isAccepted => invited != null;

  bool isExpiredWithTtl(Duration ttl) => hasExpired(
    createdAt: createdAt,
    phantomId: phantomId,
    ttl: ttl,
  );

  static bool hasExpired({
    required DateTime createdAt,
    required String? phantomId,
    required Duration ttl,
  }) => phantomId == null && createdAt.add(ttl).isBefore(clock.now());

  Map<String, Object?> get asMap => {
    'id': id,
    'issuer_id': issuer.id,
    'invited_id': invited?.id,
    'beacon_id': beaconId,
    'parent_forward_edge_id': parentForwardEdgeId,
    'addressee_name': addresseeName,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  /// GraphQL `invitationById` with `issuer { ...UserModel }` (V2 direct path).
  Map<String, Object?> get asMapWithIssuer => {
    ...asMap,
    'issuer': {
      'id': issuer.id,
      'displayName': issuer.displayName,
      'description': issuer.description,
      'my_vote': null,
      'is_mutual_friend': false,
      // gqlTypeImagePublic: `created_at` is graphQLDate — use DateTime, not ISO string.
      'image': issuer.image == null
          ? null
          : {
              'id': issuer.image!.id,
              'hash': issuer.image!.blurHash,
              'height': issuer.image!.height,
              'width': issuer.image!.width,
              'author_id': issuer.image!.authorId,
              'created_at': issuer.image!.createdAt,
            },
      'scores': <Object>[],
    },
  };
}
