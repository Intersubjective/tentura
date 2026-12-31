import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:pub_semver/pub_semver.dart';

import 'package:tentura/data/repository/app_update_repository.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';

import 'app_update_state.dart';

export 'app_update_state.dart';

/// Returns negative if [a] < [b], zero if equal, positive if [a] > [b].
int compareSemver(String a, String b) {
  List<int> parseParts(String s) {
    var t = s.trim();
    if (t.startsWith('v') || t.startsWith('V')) {
      t = t.substring(1);
    }
    final dash = t.indexOf('-');
    if (dash >= 0) {
      t = t.substring(0, dash);
    }
    final parts = t.split('.');
    return List<int>.generate(3, (i) {
      if (i >= parts.length) {
        return 0;
      }
      return int.tryParse(parts[i]) ?? 0;
    });
  }

  final pa = parseParts(a);
  final pb = parseParts(b);
  for (var i = 0; i < 3; i++) {
    final c = pa[i].compareTo(pb[i]);
    if (c != 0) {
      return c;
    }
  }
  return 0;
}

@singleton
class AppUpdateCubit extends Cubit<AppUpdateState> {
  // TODO(contract): Phase-2 DTO migration — route multi-repo orchestration through a *Case.
  // ignore: tentura_lints/cubit_requires_use_case_for_multi_repos -- min-version stream plus a store-link launch, no domain rule; *Case pending (TODO above)
  AppUpdateCubit({
    required AppUpdateRepository appUpdateRepository,
    required this._platformRepository,
  }) : _appUpdateRepository = appUpdateRepository,
       super(const AppUpdateState()) {
    // A hard rejection needs no pong or successful version lookup. It also
    // supersedes dismissal of an earlier optional update.
    _upgradeSubscription = appUpdateRepository.upgradeRequired.listen((_) {
      if (!isClosed) {
        emit(state.copyWith(updateAvailable: true, dismissed: false));
      }
    });
    _minVersionSubscription = appUpdateRepository.minClientVersionStream.listen(
      _onMinClientVersion,
      cancelOnError: false,
    );
  }

  final AppUpdateRepository _appUpdateRepository;
  final PlatformRepositoryPort _platformRepository;

  late final StreamSubscription<void> _upgradeSubscription;
  late final StreamSubscription<String> _minVersionSubscription;

  Future<void> _onMinClientVersion(String min) async {
    if (state.dismissed || state.updateAvailable) {
      return;
    }
    try {
      final current = await _platformRepository.getAppVersion();
      if (compareSemver(current, min) >= 0) {
        final deployed = await _appUpdateRepository.readDeployedWebVersion();
        if (deployed == null || Version.parse(current) >= deployed) return;
      }
      if (!isClosed && !state.dismissed && !state.updateAvailable) {
        emit(
          state.copyWith(
            updateAvailable: true,
            minVersion: min,
          ),
        );
      }
    } on Object {
      // Version check is best-effort; failures are ignored.
    }
  }

  void dismiss() {
    if (state.dismissed) {
      return;
    }
    emit(state.copyWith(dismissed: true));
  }

  @disposeMethod
  Future<void> dispose() async {
    await _upgradeSubscription.cancel();
    await _minVersionSubscription.cancel();
    return close();
  }
}
