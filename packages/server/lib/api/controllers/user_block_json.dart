import 'package:tentura_server/domain/entity/user_block_entity.dart';

/// The owner's direct block and its cascade, for the app and the agent.
Map<String, Object?> blockIntentJson(UserBlockIntentEntity intent) => {
  'cascadeMode': intent.cascadeMode,
  'inheritedCount': intent.materializedCount,
  'cascadeCapped': intent.cascadeStatus == 3,
  'cascadePending': intent.cascadeStatus == 0 || intent.cascadeStatus == 1,
};

Map<String, Object?> blockPreviewJson(BlockPreviewEntity preview) => {
  'cascadeCandidateCount': preview.cascadeCandidateCount,
  'cascadeCapped': preview.cascadeCapped,
  'openCommitmentCount': preview.openCommitmentCount,
  'willWithdrawEdge': preview.willWithdrawEdge,
};
