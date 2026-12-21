//
// ignore_for_file: prefer_void_public_cubit_methods
import 'dart:async';

import 'package:injectable/injectable.dart';

import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/app/boot_step.dart';
import 'package:tentura/env.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/user_input_exception.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/message/common_messages.dart';

import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../../domain/entity/account_entity.dart';
import '../../domain/entity/auth_recovery_outcome.dart';
import '../../domain/exception.dart';
import '../../domain/use_case/account_case.dart';
import '../../domain/use_case/auth_case.dart';
import 'auth_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';
export 'package:get_it/get_it.dart';

export 'auth_state.dart';

const _bootstrapTimeout = Duration(seconds: 10);

const _restoreRetryDelays = [
  Duration(seconds: 2),
  Duration(seconds: 5),
  Duration(seconds: 10),
  Duration(seconds: 20),
  Duration(seconds: 30),
];

typedef _RestoredSession = ({String accountId, bool sessionLost});

/// Global Cubit
@singleton
class AuthCubit extends Cubit<AuthState> {
  @FactoryMethod(preResolve: true)
  static Future<AuthCubit> hydrated(
    Env env,
    AuthCase authCase,
    AccountCase accountCase,
    ProfileRepositoryPort profileRepository,
    UiEffectPort effects,
  ) async {
    final accounts = await bootStep(
      'auth_accounts',
      accountCase.getAccountsAll,
    );
    final cubit = AuthCubit._(
      env,
      authCase,
      accountCase,
      profileRepository,
      effects,
      AuthState(
        accounts: accounts..sort(_compareAccounts),
        updatedAt: DateTime.timestamp(),
        isBootstrapping: true,
      ),
    );
    // Must finish before other singletons (ProfileCubit, FriendsCubit, …) resolve:
    // they subscribe to currentAccountChanges and fetch immediately, which throws
    // AuthenticationNoKeyException when remote auth is not restored yet.
    await bootStep('auth_bootstrap', cubit._bootstrap);
    return cubit;
  }

  AuthCubit._(
    this._env,
    this._authCase,
    this._accountCase,
    ProfileRepositoryPort profileRepository,
    this._effects,
    AuthState state,
  ) : super(state) {
    _authChanges = _authCase.currentAccountChanges().listen(
      _onAuthChanged,
      cancelOnError: false,
    );
    _sessionAccountChanges = _authCase.sessionAccountChanges.listen(
      _onSessionAccountChanged,
    );
    _profileChanges = profileRepository.changes.listen(
      _onProfileChanged,
      cancelOnError: false,
    );
  }

  final Env _env;

  final AuthCase _authCase;

  final AccountCase _accountCase;

  final UiEffectPort _effects;

  late final StreamSubscription<String> _authChanges;

  late final StreamSubscription<AuthSessionAccountChangedException>
  _sessionAccountChanges;

  Timer? _sessionAccountReload;

  late final StreamSubscription<RepositoryEvent<Profile>> _profileChanges;

  var _authTransitionDepth = 0;

  var _sessionRestoreInFlight = false;

  var _authenticatedBootNoted = false;

  String? _pendingSuppressedAccountId;

  String get inviteEmail => _env.inviteEmail;

  void _emitSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  void _emitSnackMessage(LocalizableMessage message) {
    _effects.emit(ShowMessage(message));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  @disposeMethod
  Future<void> dispose() async {
    _sessionAccountReload?.cancel();
    await _sessionAccountChanges.cancel();
    await _authChanges.cancel();
    await _profileChanges.cancel();
    return close();
  }

  void _onSessionAccountChanged(AuthSessionAccountChangedException error) {
    if (isClosed || _sessionAccountReload != null) return;
    _emitSnackError(error);
    // Let the notice render and be read before unloading. Keep the valid
    // replacement cookie so the reload can bootstrap its account.
    _sessionAccountReload = Timer(const Duration(seconds: 1), () {
      _authCase.reloadAfterRejectedSession(clearAcknowledged: true);
    });
  }

  Future<void> _bootstrap() async {
    _sessionRestoreInFlight = true;
    final restore = _restoreSessionWithRetry();
    try {
      await _applyRestoredSession(
        await restore.timeout(_bootstrapTimeout),
      );
    } on TimeoutException {
      // A slow server is not a lost session (dev 2026-10-05: a 60s
      // access-token response signed everyone out). Start on the stored
      // account and let the restore finish in the background; only a
      // rejection from the server signs the user out.
      final provisionalAccountId = await _authCase.getCurrentAccountId();
      emit(
        state.copyWith(
          isBootstrapping: false,
          currentAccountId: provisionalAccountId,
          updatedAt: DateTime.timestamp(),
        ),
      );
      unawaited(
        restore.then(
          (restored) {
            if (!isClosed && state.currentAccountId == provisionalAccountId) {
              unawaited(_applyRestoredSession(restored));
            }
          },
          onError: (Object e, StackTrace s) {
            if (!isClosed && state.currentAccountId == provisionalAccountId) {
              _emitBootstrapFailure();
            }
          },
        ),
      );
    } catch (_) {
      _emitBootstrapFailure();
    }
  }

  void _emitBootstrapFailure() => emit(
    state.copyWith(
      isBootstrapping: false,
      authRecoveryNeeded: true,
      authSessionLossCount: 1,
      updatedAt: DateTime.timestamp(),
    ),
  );

  Future<void> _applyRestoredSession(_RestoredSession restored) async {
    final accounts = await _accountCase.getAccountsAll();
    if (restored.sessionLost) {
      emit(
        state.copyWith(
          isBootstrapping: false,
          authRecoveryNeeded: true,
          authSessionLossCount: 1,
          currentAccountId: '',
          accounts: accounts,
          updatedAt: DateTime.timestamp(),
        ),
      );
      return;
    }
    emit(
      state.copyWith(
        isBootstrapping: false,
        currentAccountId: restored.accountId,
        authRecoveryNeeded: false,
        authSeedUnreadable: false,
        authSessionLossCount: 0,
        accounts: accounts,
        updatedAt: DateTime.timestamp(),
      ),
    );
  }

  /// Retries [_restoreSession] while the server is slow or unreachable. When
  /// retries run out the stored account is kept: requests refresh the token
  /// lazily, and only a server rejection signs the user out.
  Future<_RestoredSession> _restoreSessionWithRetry() async {
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          return await _restoreSession();
        } on AuthServerUnavailableException {
          if (attempt >= _restoreRetryDelays.length) {
            return (
              accountId: await _authCase.getCurrentAccountId(),
              sessionLost: false,
            );
          }
          await Future<void>.delayed(_restoreRetryDelays[attempt]);
        }
      }
    } finally {
      _sessionRestoreInFlight = false;
    }
  }

  Future<_RestoredSession> _restoreSession() async {
    final bootstrap = await _authCase.bootstrapWebSession();
    final accountId = bootstrap.currentAccountId;
    if (bootstrap.invalidSessionCookieRejected && accountId.isEmpty) {
      _authCase.reloadAfterRejectedSession(
        clearAcknowledged: bootstrap.sessionCookieClearAcknowledged,
      );
      return (accountId: '', sessionLost: false);
    }
    if (accountId.isNotEmpty) {
      if (!_authenticatedBootNoted) {
        _authenticatedBootNoted = true;
        _authCase.noteAuthenticatedBoot();
      }
      try {
        await _authCase.signInRestored(bootstrap);
      } on AuthServerUnavailableException {
        rethrow;
      } on TimeoutException {
        throw const AuthServerUnavailableException();
      } catch (e) {
        if (e is AuthSeedUnreadableException) {
          emit(state.copyWith(authSeedUnreadable: true));
        }
        await _applyRestoredSession(
          (accountId: '', sessionLost: true),
        );
        return (accountId: '', sessionLost: true);
      }
    }
    await _applyRestoredSession(
      (accountId: accountId, sessionLost: false),
    );
    return (accountId: accountId, sessionLost: false);
  }

  void noteAuthSessionLoss(Object error) {
    // While the boot restore is still retrying, auth failures from early
    // requests are expected and must not escalate to the Recover screen.
    if (error is! AuthSessionLostException || _sessionRestoreInFlight) {
      return;
    }
    final count = state.authSessionLossCount + 1;
    emit(
      state.copyWith(
        authRecoveryNeeded: true,
        authSessionLossCount: count,
        status: const StateIsSuccess(),
      ),
    );
  }

  void dismissAuthRecoveryBanner() {
    emit(
      state.copyWith(
        authRecoveryNeeded: false,
        authSeedUnreadable: false,
        status: const StateIsSuccess(),
      ),
    );
  }

  Future<void> signInAgain() async {
    await _duringAuthTransition(() async {
      emit(state.copyWith(status: StateStatus.isLoading));
      try {
        final outcome = await _authCase.signInAgain();
        final nav = _applyRecoveryOutcome(outcome);
        if (nav.pageUnloading) {
          return;
        }
        emit(
          AuthState(
            accounts: state.accounts,
            updatedAt: DateTime.timestamp(),
            pendingRecoveryNavigation: nav.pending,
          ),
        );
      } catch (e) {
        _emitSnackError(e);
      }
    });
  }

  Future<void> resetLocalAuthState() async {
    await _duringAuthTransition(() async {
      emit(state.copyWith(status: StateStatus.isLoading));
      try {
        final outcome = await _authCase.resetLocalAuthState();
        final nav = _applyRecoveryOutcome(outcome);
        if (nav.pageUnloading) {
          return;
        }
        emit(
          AuthState(
            updatedAt: DateTime.timestamp(),
            pendingRecoveryNavigation: nav.pending,
          ),
        );
      } catch (e) {
        _emitSnackError(e);
      }
    });
  }

  Future<bool> hasSeedOnlyLocalAccounts() =>
      _authCase.hasSeedOnlyLocalAccounts();

  ({bool pageUnloading, AuthRecoveryNavigation? pending}) _applyRecoveryOutcome(
    AuthRecoveryOutcome outcome,
  ) {
    switch (outcome.navigation) {
      case AuthRecoveryNavigation.webInviteLanding:
        _authCase.applyRecoveryNavigation(outcome);
        return (pageUnloading: true, pending: null);
      case AuthRecoveryNavigation.nativeLogin:
      case AuthRecoveryNavigation.nativeBack:
        return (pageUnloading: false, pending: outcome.navigation);
      case AuthRecoveryNavigation.none:
        return (pageUnloading: false, pending: null);
    }
  }

  Future<T> _duringAuthTransition<T>(Future<T> Function() action) async {
    _authTransitionDepth++;
    try {
      return await action();
    } finally {
      _authTransitionDepth--;
      if (_authTransitionDepth == 0) {
        final pendingId = _pendingSuppressedAccountId;
        _pendingSuppressedAccountId = null;
        if (pendingId != null &&
            !isClosed &&
            pendingId != state.currentAccountId) {
          _emitAuthChanged(pendingId);
        }
      }
    }
  }

  void clearPendingRecoveryNavigation() {
    if (state.pendingRecoveryNavigation == null) {
      return;
    }
    emit(
      state.copyWith(
        pendingRecoveryNavigation: null,
        status: const StateIsSuccess(),
      ),
    );
  }

  //
  //
  Future<String> getInvitationCodeFromClipboard({
    bool supressError = false,
  }) async {
    try {
      final code = await _accountCase.getCodeFromClipboard(prefix: 'I');
      if (code.isEmpty) {
        _emitSnackMessage(const NoValidCodeMessage());
      } else {
        return code;
      }
    } catch (e) {
      if (!supressError) {
        _emitSnackError(e);
      }
    }
    return '';
  }

  //
  //
  Future<String> getSeedByAccountId(String accountId) =>
      _accountCase.getSeedByAccountId(accountId);

  //
  //
  Future<String> getCodeFromClipboard() => _accountCase.getCodeFromClipboard();

  //
  //
  Future<void> openInviteEmailUrl() => _accountCase.openInviteEmailUrl();

  //
  //
  Future<void> addAccount(String? seed) async {
    if (seed == null || seed.isEmpty) {
      return;
    }
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final account = await _accountCase.addAccount(seed);
      await _accountCase.updateAccount(account);
      await _accountCase.retainOnlyAccount(account.id);
      emit(
        AuthState(
          accounts: [account],
          updatedAt: DateTime.timestamp(),
        ),
      );
    } catch (e) {
      _emitSnackError(e);
    }
  }

  ///
  /// Web recovery: validate seed, sign in, upsert local account, stay current.
  ///
  Future<void> recoverAndSignIn(String seed, {String? authAttemptId}) async {
    if (seed.trim().isEmpty) {
      return;
    }
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _accountCase.recoverFromSeedAndSignIn(
        seed,
        authAttemptId: authAttemptId,
      );
      final accounts = await _accountCase.getAccountsAll()
        ..sort(_compareAccounts);
      final currentAccountId = await _accountCase.getCurrentAccountId();
      emit(
        AuthState(
          accounts: accounts,
          currentAccountId: currentAccountId,
          updatedAt: DateTime.timestamp(),
        ),
      );
    } catch (e) {
      _emitSnackError(e);
    }
  }

  //
  //
  Future<void> signUp({
    required String displayName,
    required String invitationCode,
    required bool discoverability,
    String? handle,
  }) => _duringAuthTransition(() async {
    if (_env.needInviteCode && invitationCode.length < kIdLength) {
      return _effects.emit(
        const ShowError(InvitationCodeIsWrongException()),
      );
    }
    if (displayName.length < kTitleMinLength) {
      return _effects.emit(const ShowError(TitleTooShortException()));
    }

    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final result = await _authCase.signUp(
        invitationCode: invitationCode,
        displayName: displayName,
        discoverability: discoverability,
        handle: handle,
      );
      final newProfile = AccountEntity(
        id: result.accountId,
        displayName: displayName,
      );
      emit(
        AuthState(
          accounts: [newProfile],
          currentAccountId: newProfile.id,
          signupRequestLapsed: result.requestLapsed,
          registeredThisSession: true,
          updatedAt: DateTime.timestamp(),
        ),
      );
    } catch (e) {
      _emitSnackError(e);
    }
  });

  //
  //
  Future<void> signOut() async {
    await _duringAuthTransition(() async {
      emit(state.copyWith(status: StateStatus.isLoading));
      try {
        final outcome = await _authCase.signOut();
        final nav = _applyRecoveryOutcome(outcome);
        if (nav.pageUnloading) {
          return;
        }
        emit(
          AuthState(
            accounts: kIsWeb ? const [] : state.accounts,
            updatedAt: DateTime.timestamp(),
            pendingRecoveryNavigation: nav.pending,
          ),
        );
      } catch (e) {
        _emitSnackError(e);
      }
      _authCase.logger.fine('Sign out');
    });
  }

  ///
  /// Remove account from local storage
  ///
  Future<void> removeAccount(String id) async {
    await _duringAuthTransition(() async {
      emit(state.copyWith(status: StateStatus.isLoading));
      try {
        await _accountCase.removeAccount(id);
        final outcome = await _authCase.signOut();
        final nav = _applyRecoveryOutcome(outcome);
        if (nav.pageUnloading) {
          return;
        }
        emit(
          AuthState(
            accounts: state.accounts..removeWhere((e) => e.id == id),
            updatedAt: DateTime.timestamp(),
            pendingRecoveryNavigation: nav.pending,
          ),
        );
      } catch (e) {
        _emitSnackError(e);
      }
    });
  }

  //
  //
  Future<void> getSeedFromClipboard() async {
    try {
      await addAccount(await _accountCase.getSeedFromClipboard());
    } catch (e) {
      _emitSnackError(e);
    }
  }

  //
  //
  void _onAuthChanged(String id) {
    if (_authTransitionDepth > 0) {
      _pendingSuppressedAccountId = id;
      return;
    }
    _emitAuthChanged(id);
  }

  void _emitAuthChanged(String id) {
    emit(
      AuthState(
        accounts: state.accounts,
        currentAccountId: id,
        registeredThisSession:
            state.registeredThisSession && state.currentAccountId == id,
        isBootstrapping: state.isBootstrapping,
        authRecoveryNeeded: state.authRecoveryNeeded,
        authSessionLossCount: state.authSessionLossCount,
        updatedAt: DateTime.timestamp(),
      ),
    );
  }

  //
  //
  Future<void> _onProfileChanged(RepositoryEvent<Profile> event) async {
    switch (event) {
      case RepositoryEventDelete<Profile>():
        await removeAccount(event.value.id);

      case RepositoryEventFetch<Profile>():
      case RepositoryEventUpdate<Profile>():
        final index = state.accounts.indexWhere((e) => e.id == event.value.id);

        if (index < 0) {
          return;
        }

        final account = state.accounts[index];

        if (account.displayName == event.value.displayName &&
            account.image == event.value.image) {
          return;
        }

        try {
          final updated = account.copyWith(
            displayName: event.value.displayName,
            image: event.value.image,
          );
          await _accountCase.updateAccount(updated);

          state.accounts[index] = updated;
          emit(
            AuthState(
              accounts: state.accounts,
              currentAccountId: state.currentAccountId,
              registeredThisSession: state.registeredThisSession,
              isBootstrapping: state.isBootstrapping,
              authRecoveryNeeded: state.authRecoveryNeeded,
              authSessionLossCount: state.authSessionLossCount,
              updatedAt: DateTime.timestamp(),
            ),
          );
        } catch (e) {
          _emitSnackError(e);
        }

      case RepositoryEventCreate<Profile>():
      case RepositoryEventInvalidate<Profile>():
    }
  }

  //
  //
  static int _compareAccounts(AccountEntity left, AccountEntity right) =>
      left.id.compareTo(right.id);
}
