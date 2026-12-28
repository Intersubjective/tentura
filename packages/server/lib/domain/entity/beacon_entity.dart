import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/coordinates.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/utils/id.dart';

import 'beacon_kind.dart';
import 'image_entity.dart';
import 'user_entity.dart';

part 'beacon_entity.freezed.dart';

@freezed
abstract class BeaconEntity with _$BeaconEntity {
  static String get newId => generateId('B');

  const factory BeaconEntity({
    required String id,
    required String title,
    required UserEntity author,
    required DateTime createdAt,
    required DateTime updatedAt,
    @Default(BeaconStatus.open) BeaconStatus status,
    DateTime? statusChangedAt,
    @Default('') String description,
    @Default([]) List<ImageEntity> images,
    Coordinates? coordinates,
    String? addressLabel,
    DateTime? startAt,
    DateTime? endAt,

    /// Selected calendar day at UTC midnight, when the author picked a date.
    DateTime? deadlineDate,
    DateTime? expiresAt,
    String? context,
    Set<String>? tags,
    @Default(<String>{}) Set<String> needs,
    String? primaryNeedSlug,
    String? heroIconId,
    String? heroColorId,
    String? coverImageId,
    @Default(BeaconCoverSource.photo) BeaconCoverSource coverSource,
    String? coverThumbImageId,
    String? lineageParentBeaconId,
    String? lineageRootBeaconId,
    String? parentBeaconId,
    DateTime? publishedAt,
    @Default(true) bool isDiscoverable,
    @Default(BeaconKind.request) BeaconKind kind,
    @Default(BeaconForwardPolicyValue.open)
    BeaconForwardPolicyValue forwardPolicy,
    DateTime? lastActivityAt,
    String? postRootMessageId,
  }) = _BeaconEntity;

  const BeaconEntity._();

  bool get isActive => status == BeaconStatus.open;

  bool get isCancelled => status == BeaconStatus.cancelled;

  bool get isDeleted => status == BeaconStatus.deleted;

  bool get isWrappingUp => status == BeaconStatus.reviewOpen;

  bool get isFinished => status.isFinished;

  bool get allowsCoordination => status.allowsCoordination;

  bool get allowsForward => status.allowsForward;

  bool get isLifecycleActive => status.isActiveSection;

  bool get isLifecycleClosed =>
      status == BeaconStatus.cancelled ||
      status == BeaconStatus.deleted ||
      status == BeaconStatus.closed;

  /// Helper may withdraw in every non-final published status, Wrapping up
  /// included (#489).
  bool get allowsBeaconWithdraw => status.allowsCoordination;

  bool get hasImage => images.isNotEmpty;

  String get imageUrl => hasImage
      ? uploadedImageUrl(author.id, images.first.id)
      : kBeaconPlaceholderUrl;

  /// V2 GraphQL `Beacon` shape (camelCase); keep in sync with `gqlTypeBeacon` in custom_types.dart.
  Map<String, Object?> get asJson => {
    'id': id,
    'addressLabel': addressLabel,
    'primaryNeedSlug': primaryNeedSlug,
    'heroIconId': heroIconId,
    'heroColorId': heroColorId,
    'coverImageId': coverImageId,
    'coverSource': coverSource.wireValue,
    'coverThumbImageId': coverThumbImageId,
    'isDiscoverable': isDiscoverable,
  };
}
