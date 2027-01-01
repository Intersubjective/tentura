import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/user_trust_edge_repository_port.dart';

@Injectable(
  as: UserTrustEdgeRepositoryPort,
  env: [Environment.test],
  order: 1,
)
class UserTrustEdgeRepositoryMock implements UserTrustEdgeRepositoryPort {
  const UserTrustEdgeRepositoryMock();

  @override
  Future<void> setVoteAmountAndApplyEvidence({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) async {}

  @override
  Future<void> setVoteAmountAndApplyEvidenceInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) async {}

  @override
  Future<bool> setVoteAmountAndDetectMutualFormationInTransaction({
    required String subjectUserId,
    required String objectUserId,
    required int newAmount,
    bool confirmTrustLoss = false,
  }) async => false;
}
