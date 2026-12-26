import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';

import '../../data/repository/invitation_repository.dart';

import 'package:tentura/app/platform/landing_redirect.dart';
import 'package:tentura/beacon_detail_path.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura_root/domain/entity/localizable.dart';

import '../../domain/entity/invite_preview.dart';
import '../../domain/invite_code.dart';
import '../../domain/port/invitation_accept_port.dart';
import '../../domain/exception.dart';
import '../message/accept_invite_messages.dart';
import 'accept_invite_state.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';

export 'accept_invite_state.dart';

@injectable
class AcceptInviteCubit extends Cubit<AcceptInviteState> {
  @factoryMethod
  AcceptInviteCubit(
    InvitationRepository repository,
    UiEffectPort effects,
    PostJoinNavigationCubit postJoinNavigation,
  ) : _repository = repository,
      _effects = effects,
      _postJoinNavigation = postJoinNavigation,
      super(const AcceptInviteState());

  @visibleForTesting
  AcceptInviteCubit.withPort(
    InvitationAcceptPort repository, {
    UiEffectPort? effects,
    PostJoinNavigationCubit? postJoinNavigation,
  }) : _repository = repository,
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       _postJoinNavigation =
           postJoinNavigation ?? GetIt.I<PostJoinNavigationCubit>(),
       super(const AcceptInviteState());

  final InvitationAcceptPort _repository;

  final UiEffectPort _effects;

  final PostJoinNavigationCubit _postJoinNavigation;
  int _previewGeneration = 0;
  String? _requestId;

  static const _previewAuthRetryDelays = [
    Duration(milliseconds: 250),
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 2),
    Duration(seconds: 2),
    Duration(seconds: 2),
  ];

  void _emitSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  Future<void> start(String rawCode, {String? requestId}) async {
    if (isClosed) return;
    final generation = ++_previewGeneration;
    _requestId = requestId;
    final code = normalizeInviteCode(rawCode);
    emit(AcceptInviteState(code: code));
    final formatMessage = inviteCodeFormatMessage(rawCode);
    if (formatMessage != null) {
      _finishWithMessage(formatMessage);
      return;
    }
    for (var attempt = 0; ; attempt++) {
      if (isClosed || generation != _previewGeneration) return;
      try {
        final repository = _repository;
        final preview =
            await (requestId != null &&
                    requestId.isNotEmpty &&
                    repository is RequestInvitePreviewPort
                ? repository.fetchRequestInvitePreview(code, requestId)
                : repository.fetchInvitePreview(code));
        if (isClosed || generation != _previewGeneration) return;
        await _handlePreview(code, preview);
        return;
      } on InvitationAuthLost catch (e) {
        if (isClosed || generation != _previewGeneration) return;
        // Cold-start auth can become ready after the first preview. Only a
        // successful anonymous preview is evidence that signup is needed.
        if (attempt == _previewAuthRetryDelays.length) {
          _emitSnackError(e);
          return;
        }
        await Future<void>.delayed(_previewAuthRetryDelays[attempt]);
      } catch (e) {
        if (isClosed || generation != _previewGeneration) return;
        _emitSnackError(e);
        return;
      }
    }
  }

  Future<void> confirmAccept() async {
    final code = state.code;
    if (code.isEmpty) {
      _goHome();
      return;
    }
    final pendingInvite = state.pendingInvite;
    final beacon = pendingInvite?.beacon;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final result = await _repository.acceptExistingInvite(code);
      if (isClosed || state.code != code) return;
      // Admission completes this invite even if a same-code preview is pending.
      ++_previewGeneration;
      if (result == ExistingInviteAcceptance.requestLapsed) {
        _finishWithMessage(null);
      } else if (beacon != null && beacon.id.isNotEmpty) {
        _postJoinNavigation.setFromBeaconInvite(
          beaconId: beacon.id,
          beaconTitle: beacon.title,
          inviterName: pendingInvite?.inviter.displayName ?? '',
          showSnackbar: true,
          isPost: beacon.isPost,
        );
        _finishWithMessage(null, navigateToInbox: true);
      } else if (pendingInvite case (
        :final inviter,
        beacon: _,
        phantomInvite: true,
      )) {
        _finishWithMessage(
          InviteMapConfirmationMessage(
            inviter.displayName,
            inviterId: inviter.id,
          ),
        );
      } else {
        _finishWithMessage(const InviteAcceptedMessage());
      }
      if (result != ExistingInviteAcceptance.requestLapsed) {
        reportNotificationMoment(NotificationOfferTrigger.invitationAccepted);
      }
    } on InvitationNoLongerValid {
      _finishWithMessage(const InviteNotFoundMessage());
    } on InvitationSelfOrInvalid {
      _finishWithMessage(const InviteOwnInviteMessage());
    } on InvitationAuthLost {
      _bounceUnauthenticated(code);
    } catch (e) {
      _emitSnackError(e);
    }
  }

  void cancelAccept() => _goHome();

  Future<void> _handlePreview(String code, InvitePreview preview) async {
    final readOnly =
        preview.callerStatus == InviteCallerStatus.existingUser &&
        preview.hasClosedRequest;
    if (preview case InvitePreview(
      codeStatus: InviteCodeStatus.consumed,
      callerStatus: InviteCallerStatus.existingUser,
      phantomInvite: true,
      beacon: InvitePreviewBeacon(:final id, lapsed: false, isPost: false),
    ) when id.isNotEmpty && id == _requestId) {
      emit(state.copyWith(status: StateStatus.isSuccess));
      _effects.emit(NavigatePush(beaconDetailPathFor(id, isPost: false)));
      return;
    }
    switch (preview.codeStatus) {
      case InviteCodeStatus.blocked:
        _finishWithMessage(const InviteUnavailableToYouMessage());
        return;
      case InviteCodeStatus.invalid || InviteCodeStatus.consumed when readOnly:
        break;
      case InviteCodeStatus.invalid:
        _finishWithMessage(const InviteNotFoundMessage());
        return;
      case InviteCodeStatus.consumed:
      case InviteCodeStatus.expired:
        _finishWithMessage(const InviteNoLongerValidMessage());
        return;
      case InviteCodeStatus.available:
        break;
    }
    switch (preview.callerStatus) {
      case InviteCallerStatus.isInviter:
        _finishWithMessage(InviteOwnInviteLinkMessage(code: code));
      case InviteCallerStatus.alreadyFriends:
        _finishWithMessage(const InviteAlreadyFriendsMessage());
      case InviteCallerStatus.anonymous:
        _bounceUnauthenticated(code, preview: preview);
      case InviteCallerStatus.existingUser:
        final inviter = preview.inviter;
        if (inviter == null || inviter.id.isEmpty) {
          _finishWithMessage(const InviteNoLongerValidMessage());
          return;
        }
        final repository = _repository;
        if (readOnly &&
            preview.isAvailable &&
            repository is RequestInvitePreviewPort) {
          await repository.recordClosedRequestOpened(
            code,
            requestId: _requestId,
          );
          if (isClosed) return;
        }
        emit(
          state.copyWith(
            status: StateStatus.isSuccess,
            code: readOnly ? '' : code,
            pendingInvite: (
              inviter: inviter.toProfile(),
              beacon: preview.beacon,
              phantomInvite: preview.phantomInvite,
            ),
          ),
        );
    }
  }

  void _finishWithMessage(
    LocalizableMessage? message, {
    bool navigateToInbox = false,
  }) {
    if (message != null) {
      _effects.emit(ShowMessage(message));
    }
    _effects.emit(
      NavigateReplace(
        navigateToInbox
            ? NavigateReplaceTarget.homeInboxTab
            : NavigateReplaceTarget.home,
      ),
    );
    emit(
      state.copyWith(
        status: const StateIsSuccess(),
        pendingInvite: null,
      ),
    );
  }

  void _goHome() {
    _effects.emit(const NavigateReplace(NavigateReplaceTarget.home));
    emit(
      state.copyWith(
        status: const StateIsSuccess(),
        pendingInvite: null,
        pendingSignupCode: null,
      ),
    );
  }

  void _bounceUnauthenticated(String code, {InvitePreview? preview}) {
    if (kIsWeb &&
        goToLanding(
          invitePath: inviteLandingUri(code, requestId: _requestId).toString(),
        )) {
      return;
    }
    final beacon = preview?.beacon;
    final inviter = preview?.inviter;
    final showLapsedNotice =
        !kIsWeb &&
        beacon?.lapsed == true &&
        inviter != null &&
        inviter.id.isNotEmpty;
    emit(
      state.copyWith(
        status: const StateIsSuccess(),
        pendingInvite: showLapsedNotice
            ? (
                inviter: inviter.toProfile(),
                beacon: beacon,
                phantomInvite: false,
              )
            : null,
        pendingSignupCode: code,
      ),
    );
  }

  void clearPendingSignupNavigation() {
    if (state.pendingSignupCode == null) return;
    emit(
      state.copyWith(
        pendingSignupCode: null,
        pendingInvite: null,
      ),
    );
  }
}
