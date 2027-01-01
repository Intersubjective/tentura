import 'dart:async';
import 'package:injectable/injectable.dart';
import 'package:synchronized/synchronized.dart';

import 'package:tentura_root/domain/entity/localizable.dart';
import 'package:tentura/domain/exception/credential_exception.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/message/common_messages.dart';
import 'package:tentura/ui/util/copy_text_to_clipboard.dart';
import 'package:tentura/ui/widget/browser_context_menu_hold.dart';

import '../../domain/entity/agent_grant.dart';
import '../../domain/entity/agent_operation.dart';
import '../../domain/entity/web_link_provider.dart';
import '../../domain/use_case/credentials_case.dart';
import 'credentials_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'credentials_state.dart';

@injectable
class CredentialsCubit extends Cubit<CredentialsState> {
  CredentialsCubit(
    this._case,
    this._platformRepository,
    this._effects,
  ) : super(
        CredentialsState(
          updatedAt: DateTime.timestamp(),
          isWeb: BrowserContextMenuHold.onWeb,
        ),
      ) {
    unawaited(fetch());
  }

  final CredentialsCase _case;
  final PlatformRepositoryPort _platformRepository;
  final UiEffectPort _effects;
  final _grantLock = Lock();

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

  Future<void> fetch() async {
    await Future.wait([
      _fetchCredentials(),
      _grantLock.synchronized(_fetchAgentGrants),
    ]);
  }

  Future<void> _fetchCredentials() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final methods = await _case.fetch();
      emit(
        state.copyWith(
          credentials: methods.credentials,
          linkableProviders: methods.linkableProviders,
          status: StateStatus.isSuccess,
          updatedAt: DateTime.timestamp(),
        ),
      );
    } catch (e) {
      _emitSnackError(e);
    }
  }

  Future<void> _fetchAgentGrants() async {
    if (isClosed) return;
    try {
      final grants = await _case.fetchAgentGrants();
      if (!isClosed) {
        emit(state.copyWith(agentGrants: List.unmodifiable(grants)));
      }
    } on Object catch (error) {
      if (!isClosed) _effects.emit(ShowError(error));
    }
  }

  Future<bool> disableGrantScope(String id, String scope) => _updateGrant(
    id,
    (grant) => grant.copyWith(
      scopes: grant.scopes.where((value) => value != scope).toList(),
    ),
  );

  Future<bool> setGrantConfirmation(String id, AgentConfirmMode mode) =>
      _updateGrant(
        id,
        (grant) => grant.copyWith.policy(confirmMode: mode),
      );

  Future<bool> setGrantAdmission(String id, AgentAdmissionMode mode) =>
      _updateGrant(
        id,
        (grant) => grant.copyWith.policy(admissionMode: mode),
      );

  Future<bool> setGrantBudget(String id, int? budget) => _updateGrant(
    id,
    (grant) => grant.copyWith.policy(dailyOutwardBudget: budget),
  );

  Future<bool> _updateGrant(
    String id,
    AgentGrant Function(AgentGrant) change,
  ) => _mutateGrant(id, (grant) async {
    final updated = change(grant);
    if (updated == grant) return;
    try {
      await _case.updateAgentGrant(updated);
    } finally {
      // Both a successful edit and a stale rejection require a fresh version.
      await _fetchAgentGrants();
    }
  });

  Future<bool> revokeAgentGrant(String id) => _mutateGrant(id, (grant) async {
    await _case.revokeAgentGrant(id);
    _replaceGrant(grant.copyWith(revoked: true));
    await _fetchAgentGrants();
  });

  Future<bool> _mutateGrant(
    String id,
    Future<void> Function(AgentGrant) mutate,
  ) async {
    if (state.isUpdatingGrant) return false;
    emit(state.copyWith(isUpdatingGrant: true));
    try {
      return await _grantLock.synchronized(() async {
        final grant = state.agentGrants
            ?.where((grant) => grant.id == id)
            .firstOrNull;
        if (isClosed || grant == null || grant.revoked) return false;
        await mutate(grant);
        return true;
      });
    } on Object catch (error) {
      if (!isClosed) _effects.emit(ShowError(error));
      return false;
    } finally {
      if (!isClosed) emit(state.copyWith(isUpdatingGrant: false));
    }
  }

  void _replaceGrant(AgentGrant updated) {
    final grants = state.agentGrants;
    if (isClosed || grants == null) return;
    emit(
      state.copyWith(
        agentGrants: List.unmodifiable([
          for (final grant in grants)
            if (grant.id == updated.id) updated else grant,
        ]),
      ),
    );
  }

  Future<AgentOperationPage> fetchAgentOperations(
    String grantId, {
    String? cursor,
  }) => _grantLock.synchronized(
    () => _case.fetchAgentOperations(grantId, cursor: cursor),
  );

  Future<void> undoAgentOperation(String id, {bool confirmTrustLoss = false}) =>
      _grantLock.synchronized(
        () => _case.undoAgentOperation(id, confirmTrustLoss: confirmTrustLoss),
      );

  Future<void> remove(String id) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.remove(id);
      await _fetchCredentials();
    } catch (e) {
      _emitSnackError(_case.mapRemoveError(e));
    }
  }

  /// Returns the generated seed when linking succeeds (show-once backup).
  Future<String?> linkRecoverySeed() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final seed = await _case.linkRecoverySeed();
      await _fetchCredentials();
      _emitSnackMessage(const CredentialLinkedMessage('seed'));
      return seed;
    } catch (e) {
      _emitSnackError(_case.mapLinkError(e));
      return null;
    }
  }

  Future<void> linkGoogleNative() async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.linkGoogleNative();
      await _fetchCredentials();
      _emitSnackMessage(const CredentialLinkedMessage('google'));
    } catch (e) {
      _emitSnackError(_case.mapLinkError(e));
    }
  }

  Future<void> linkWeb(WebLinkProvider provider) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final url = await _case.linkStartUrl(provider);
      await _platformRepository.launchUri(Uri.parse(url));
      emit(state.copyWith(status: StateStatus.isSuccess));
    } catch (e) {
      _emitSnackError(_case.mapLinkError(e));
    }
  }

  Future<void> copyAssistantConnector(String url) async {
    if (await copyTextToClipboard(url) && !isClosed) {
      _effects.emit(const ShowMessage(ClipboardCopiedMessage()));
    }
  }

  Future<void> openAssistantGuide(Uri guide) async {
    try {
      await _platformRepository.launchUserLink(guide);
    } on Exception catch (error) {
      if (!isClosed) _effects.emit(ShowError(error));
    }
  }

  Future<void> startEmailLink(String email) async {
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _case.startEmailLink(email.trim());
      _emitSnackMessage(const CredentialEmailLinkSentMessage());
    } catch (e) {
      _emitSnackError(_case.mapLinkError(e));
    }
  }

  void notifyLinkedFromRedirect(String method) {
    unawaited(_fetchCredentials());
    _emitSnackMessage(CredentialLinkedMessage(method));
  }
}
