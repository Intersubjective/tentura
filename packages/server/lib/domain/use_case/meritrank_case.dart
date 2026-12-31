import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/policy/mr_privilege_policy.dart';
import 'package:tentura_server/domain/port/meritrank_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';

import '../enum.dart';
import '_use_case_base.dart';

@Singleton(order: 2)
final class MeritrankCase extends UseCaseBase {
  MeritrankCase(
    this._userRepository,
    this._meritrankRepository, {
    required super.env,
    required super.logger,
  });

  final UserRepositoryPort _userRepository;

  final MeritrankRepositoryPort _meritrankRepository;

  Future<int> init({
    required String userId,
    Iterable<UserRoles>? userRoles,
    bool? forceCalculate,
  }) async {
    await ensureMrPrivilege(
      _userRepository,
      userId: userId,
      userRoles: userRoles,
    );

    logger.info('meritrank reset by $userId');
    await _meritrankRepository.reset();

    final initResult = await _meritrankRepository.init();

    if (forceCalculate ?? false) {
      await _meritrankRepository.calculate(
        timeout: env.meritrankCalculateTimeout,
      );
    }

    return initResult;
  }
}
