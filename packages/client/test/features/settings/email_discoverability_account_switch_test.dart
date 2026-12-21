import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/settings/domain/port/email_discoverability_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/email_discoverability_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

void main() {
  test(
    'a pending email choice does not answer setup for the next account',
    () async {
      final auth = _SwitchableAuth();
      final repository = _AccountSettings(() => auth.state.currentAccountId);
      final cubit = EmailDiscoverabilityCubit(
        repository,
        auth,
        FakeUiEffectPort(),
      );
      addTearDown(auth.close);
      addTearDown(cubit.close);

      const unanswered = (
        enabled: true,
        explainerDismissed: false,
        saving: false,
      );
      expect(await _settledState(cubit), unanswered);
      cubit.setEnabled(false);
      await repository.settingStarted.future.timeout(
        const Duration(seconds: 2),
      );
      expect(cubit.state?.saving, isTrue);

      auth.switchTo('second');
      await pumpEventQueue(times: 1);
      expect(cubit.state, unanswered);

      repository.releaseSettingWrite.complete();
      await pumpEventQueue(times: 1);
      expect(
        cubit.state,
        unanswered,
        reason: 'The result belongs to the first account',
      );

      expect(
        repository.dismissalAccounts,
        isNot(contains('second')),
        reason:
            'Completing the first write must not send a dismissal for the second account',
      );

      auth.switchTo('first');
      await pumpEventQueue(times: 1);
      expect(cubit.state, (
        enabled: false,
        explainerDismissed: true,
        saving: false,
      ));

      // Rebind so the second account's displayed choice comes from persistence,
      // not from the state snapshot taken before the pending response arrived.
      auth.switchTo('second');
      await pumpEventQueue(times: 1);
      expect(
        cubit.state,
        unanswered,
        reason: 'The second account never answered',
      );
    },
  );

  test(
    'a failed email choice after an account switch changes neither account',
    () async {
      final auth = _SwitchableAuth();
      final repository = _AccountSettings(() => auth.state.currentAccountId);
      final effects = FakeUiEffectPort();
      final cubit = EmailDiscoverabilityCubit(repository, auth, effects);
      addTearDown(auth.close);
      addTearDown(cubit.close);

      const unanswered = (
        enabled: true,
        explainerDismissed: false,
        saving: false,
      );
      expect(await _settledState(cubit), unanswered);
      cubit.setEnabled(false);
      await repository.settingStarted.future.timeout(
        const Duration(seconds: 2),
      );

      auth.switchTo('second');
      await pumpEventQueue(times: 1);
      repository.releaseSettingWrite.completeError(StateError('write failed'));
      await pumpEventQueue(times: 1);

      expect(cubit.state, unanswered);
      expect(repository.dismissalAccounts, isEmpty);
      expect(
        effects.emitted.whereType<ShowError>(),
        isEmpty,
        reason: 'The failure belongs to the first account',
      );

      auth.switchTo('first');
      await pumpEventQueue(times: 1);
      expect(
        cubit.state,
        unanswered,
        reason: 'A failed write leaves the first account unanswered',
      );
      auth.switchTo('second');
      await pumpEventQueue(times: 1);
      expect(cubit.state, unanswered);
    },
  );

  test(
    'a successful email choice stays answered even if a separate dismissal '
    'request would fail',
    () async {
      final auth = _SwitchableAuth();
      final repository = _AccountSettings(() => auth.state.currentAccountId)
        ..failDismissal = true;
      final effects = FakeUiEffectPort();
      final cubit = EmailDiscoverabilityCubit(repository, auth, effects);
      addTearDown(auth.close);
      addTearDown(cubit.close);

      await _settledState(cubit);
      cubit.setEnabled(false);
      await repository.settingStarted.future.timeout(
        const Duration(seconds: 2),
      );
      repository.releaseSettingWrite.complete();
      await pumpEventQueue(times: 3);

      expect(cubit.state, (
        enabled: false,
        explainerDismissed: true,
        saving: false,
      ));
      expect(effects.emitted.whereType<ShowError>(), isEmpty);
    },
  );
}

Future<EmailDiscoverabilityState?> _settledState(
  EmailDiscoverabilityCubit cubit,
) => cubit.stream
    .firstWhere((state) => state != null && !state.saving)
    .timeout(const Duration(seconds: 2));

class _SwitchableAuth extends Fake implements AuthCubit {
  final _changes = StreamController<AuthState>.broadcast();

  @override
  AuthState state = AuthState(
    updatedAt: DateTime(2026),
    currentAccountId: 'first',
  );

  @override
  Stream<AuthState> get stream => _changes.stream;

  void switchTo(String accountId) {
    state = state.copyWith(currentAccountId: accountId);
    _changes.add(state);
  }

  @override
  Future<void> close() => _changes.close();
}

class _AccountSettings implements EmailDiscoverabilityRepositoryPort {
  _AccountSettings(this.currentAccount);

  final String Function() currentAccount;
  final settingStarted = Completer<void>();
  final releaseSettingWrite = Completer<void>();
  final dismissalAccounts = <String>[];
  var failDismissal = false;
  final _enabled = <String, bool>{};
  final _answered = <String>{};

  @override
  Future<bool> fetchEnabled() async => _enabled[currentAccount()] ?? true;

  @override
  Future<bool> isExplainerDismissed() async =>
      _answered.contains(currentAccount());

  @override
  Future<bool> setEnabled({required bool enabled}) async {
    final account = currentAccount();
    settingStarted.complete();
    await releaseSettingWrite.future;
    _enabled[account] = enabled;
    _answered.add(account);
    return enabled;
  }

  @override
  Future<void> dismissExplainer() async {
    // Like a fresh authenticated request, this targets the active account at
    // the time of this call, not the account of the earlier setting request.
    final account = currentAccount();
    dismissalAccounts.add(account);
    if (failDismissal) throw StateError('dismissal request failed');
    _answered.add(account);
  }
}
