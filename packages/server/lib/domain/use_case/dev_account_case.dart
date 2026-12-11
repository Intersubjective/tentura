import '../entity/account_credential_entity.dart';
import '../exception.dart';
import '../port/dev_puppet_repository_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import 'credential_auth_case.dart';
import 'invitation_case.dart';

final class DevAccountCase {
  const DevAccountCase(
    this._puppets,
    this._credentials,
    this._invites,
    this._unitOfWork,
  );

  final DevPuppetAccountPort _puppets;
  final CredentialAuthCase _credentials;
  final InvitationCase _invites;
  final MutatingUnitOfWorkPort _unitOfWork;

  static const _dailyCap = 500;

  Future<DevPuppetAccount> create({
    required String runId,
    required String key,
    required String displayName,
    String? invitedBy,
  }) => _unitOfWork.run(
    action: () async {
      await _puppets.lockCreation();
      final existing = await _puppets.findByKey(runId: runId, key: key);
      if (existing != null) return existing;
      if (await _puppets.countCreatedToday() >= _dailyCap) {
        final now = DateTime.timestamp();
        final tomorrow = DateTime.utc(now.year, now.month, now.day + 1);
        throw RateLimitedException(
          description: 'Dev account daily cap reached',
          retryAfterSeconds: tomorrow.difference(now).inSeconds + 1,
        );
      }
      if (invitedBy != null && !await _puppets.isPuppet(invitedBy)) {
        throw const DevPuppetPrincipalRefused(DevPuppetRefusalKind.notPuppet);
      }

      final signup = await _credentials.resolveOrCreate(
        type: CredentialType.emailOtp,
        identifier: 'dev-$runId-$key@test.tentura.local',
        displayName: displayName,
        requireNew: true,
        bypassInviteForNewAccount: invitedBy == null,
        issueInvite: invitedBy == null
            ? null
            : () async => (await _invites.create(
                userId: invitedBy,
                addresseeName: displayName,
              )).id,
      );
      final puppet = (userId: signup.accountId, runId: runId, key: key);
      await _puppets.register(puppet);
      return puppet;
    },
  );

  Future<List<DevPuppetAccount>> list({String? runId}) =>
      _puppets.list(runId: runId);
}
