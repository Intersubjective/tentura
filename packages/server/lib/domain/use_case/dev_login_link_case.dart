import '../port/dev_puppet_repository_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import '../util/oauth_secret.dart';
import 'session_case.dart';

final class DevLoginLinkCase {
  const DevLoginLinkCase(this._puppets, this._sessions, this._unitOfWork);

  final DevPuppetLoginPort _puppets;
  final SessionCase _sessions;
  final MutatingUnitOfWorkPort _unitOfWork;

  Future<String> issue(String userId) async {
    final token = newOAuthSecret();
    final stored = await _puppets.storeLoginLink(
      userId: userId,
      tokenHash: hashOAuthSecret(token),
      lifetime: const Duration(minutes: 10),
    );
    if (!stored) {
      throw const DevPuppetPrincipalRefused(DevPuppetRefusalKind.notPuppet);
    }
    return token;
  }

  Future<String?> redeem(String token) => _unitOfWork.run(
    action: () async {
      final userId = await _puppets.claimLoginLink(hashOAuthSecret(token));
      if (userId == null || !await _puppets.lockLoginPuppet(userId)) {
        return null;
      }
      return _sessions.createSession(accountId: userId);
    },
  );
}
