import 'package:tentura_root/domain/entity/coordinates.dart';

import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/post_parent_stage.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_command_port.dart';

/// Nested child create/publish command surface for [BeaconCase] delegation.
abstract class BeaconChildCreatePort {
  /// [factIds] are parent facts to bring along: each one the actor may copy
  /// lands in the child as a copy; any other is skipped.
  Future<BeaconChildCreateResult> createChild({
    required String actorUserId,
    required String parentBeaconId,
    required String clientCommandId,
    required String title,
    required bool draft,
    String? sourceMessageId,
    String? description,
    String? context,
    String? tags,
    String? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    bool primaryNeedSlugProvided = false,
    DateTime? endAt,
    DateTime? startAt,
    Coordinates? coordinates,
    String? addressLabel,
    List<String> factIds = const [],
  });

  /// Budding: the only way to create a child under a Post (Arch §4.2).
  /// See `BeaconChildCreateCase.createChildUnderPost`.
  ///
  /// [sourceMessageId] is optional (own-message prefill / notice only); Post
  /// buds are unlimited and do not bind `beacon_promotions.source_message_id`.
  ///
  /// [factIds] are Post facts ticked to come along (plan §5.7): each one the
  /// budder may copy lands in the child as a copy; any other is skipped.
  Future<BeaconChildCreateResult> createChildUnderPost({
    required String actorUserId,
    required String postId,
    required String clientCommandId,
    required String title,
    String? sourceMessageId,
    String? description,
    String? context,
    String? tags,
    String? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    bool primaryNeedSlugProvided = false,
    DateTime? endAt,
    DateTime? startAt,
    Coordinates? coordinates,
    String? addressLabel,
    bool isDiscoverable = false,
    Map<String, Object?> budInput = const {},
    PostParentStage? stage,
    List<String> factIds = const [],
  });

  Future<BeaconEntity> publishDraft({
    required String actorUserId,
    required String childBeaconId,
  });
}
