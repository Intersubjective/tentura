import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/attention/attention_actor_profiles_case.dart';
import 'package:tentura/domain/entity/author_invite.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/message/author_invite_declined_message.dart';
import 'package:tentura/features/notification/ui/report_notification_moment.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

/// The viewer's own pending author invite on the Request they are looking
/// at (#664), with the inviter's profile once it has loaded.
@immutable
final class BeaconMyInviteState {
  const BeaconMyInviteState({this.invite, this.inviter, this.busy = false})
    : loading = false;

  const BeaconMyInviteState.loading()
    : invite = null,
      inviter = null,
      busy = false,
      loading = true;

  /// Null when the viewer has no pending invite on this Request.
  final PendingAuthorInvite? invite;
  final Profile? inviter;

  /// An accept or decline is on its way.
  final bool busy;

  final bool loading;
}

/// The invitation banner on the Request page (#664): the same «Принять» /
/// «Не смогу» as the Activity invite card, for an invitee who opened the
/// Request itself (e.g. from the Post's bud notice).
///
/// Reads `myPendingAuthorInvites` and keeps the one for [beaconId].
final class BeaconMyInviteCubit extends Cubit<BeaconMyInviteState> {
  BeaconMyInviteCubit({
    required this.beaconId,
    AuthorInviteCase? authorInviteCase,
    AttentionActorProfilesCase? actorProfiles,
    InboxCase? inboxCase,
    UiEffectPort? effects,
    this.onAnswered,
  }) : _invites = authorInviteCase ?? GetIt.I<AuthorInviteCase>(),
       _inbox = inboxCase ?? GetIt.I<InboxCase>(),
       _profiles =
           actorProfiles ??
           (GetIt.I.isRegistered<AttentionActorProfilesCase>()
               ? GetIt.I<AttentionActorProfilesCase>()
               : null),
       _effects =
           effects ??
           (GetIt.I.isRegistered<UiEffectPort>()
               ? GetIt.I<UiEffectPort>()
               : null),
       super(const BeaconMyInviteState.loading());

  final String beaconId;

  /// Called once the server took the answer: the Request page reloads, so
  /// an accepted invitee lands inside at once. `accepted` is «Принять».
  final Future<void> Function({bool accepted})? onAnswered;

  final AuthorInviteCase _invites;

  /// Keeps the rejection dialog's note on the inbox row after a decline —
  /// the same [InboxCase.recordInviteDeclineNote] the Activity card uses.
  final InboxCase _inbox;
  final AttentionActorProfilesCase? _profiles;
  final UiEffectPort? _effects;

  Future<void> load() async {
    try {
      final pending = await _invites.myPending();
      final invite = pending.where((i) => i.beaconId == beaconId).firstOrNull;
      if (isClosed) return;
      emit(BeaconMyInviteState(invite: invite, inviter: state.inviter));
      if (invite == null) return;
      final profiles = await _profiles?.resolve({invite.inviterId});
      final inviter = profiles?[invite.inviterId];
      if (isClosed || inviter == null || state.invite?.id != invite.id) return;
      emit(
        BeaconMyInviteState(
          invite: state.invite,
          inviter: inviter,
          busy: state.busy,
        ),
      );
    } on Object {
      // An unavailable invite lookup does not block the rest of the Request.
      if (!isClosed && state.loading) emit(const BeaconMyInviteState());
    }
  }

  /// «Принять»: the viewer's own confirmation; the author already asked.
  Future<void> accept() => _answer((inviteId) async {
    await _invites.accept(inviteId);
    reportNotificationMoment(NotificationOfferTrigger.invitationAccepted);
  }, accepted: true);

  /// «Не смогу», with the rejection dialog's optional [message].
  Future<void> decline({String message = ''}) async {
    final invite = state.invite;
    await _answer(_invites.decline, note: message);
    // Taken (the banner is gone): offer to take it back.
    if (invite == null || isClosed || state.invite != null) return;
    var undone = false;
    _effects?.emit(
      ShowMessage(
        AuthorInviteDeclinedMessage(() {
          if (undone) return;
          undone = true;
          unawaited(_undoDecline(invite, message));
        }),
      ),
    );
  }

  Future<void> _undoDecline(PendingAuthorInvite invite, String message) async {
    try {
      await _invites.revertDecline(invite.id);
    } on Object catch (error) {
      if (!isClosed) _effects?.emit(ShowError(error));
      return;
    }
    if (isClosed) return;
    emit(BeaconMyInviteState(invite: invite, inviter: state.inviter));
    await _inbox.forgetInviteDeclineNote(beaconId: beaconId, message: message);
  }

  Future<void> _answer(
    Future<void> Function(String inviteId) send, {
    bool accepted = false,
    String note = '',
  }) async {
    final invite = state.invite;
    if (invite == null || state.busy) return;
    emit(
      BeaconMyInviteState(invite: invite, inviter: state.inviter, busy: true),
    );
    try {
      await send(invite.id);
    } on Object catch (error) {
      if (isClosed) return;
      _effects?.emit(ShowError(error));
      emit(BeaconMyInviteState(invite: invite, inviter: state.inviter));
      // Expired, withdrawn, already answered elsewhere: show what is left.
      await load();
      return;
    }
    if (isClosed) return;
    await _inbox.recordInviteDeclineNote(beaconId: beaconId, message: note);
    // Keep the decision visible until the Request reflects the answer.
    await onAnswered?.call(accepted: accepted);
    if (!isClosed) emit(BeaconMyInviteState(inviter: state.inviter));
  }
}
