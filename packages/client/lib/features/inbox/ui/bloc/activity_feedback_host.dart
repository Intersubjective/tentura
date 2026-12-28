import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura/features/settings/domain/use_case/quiet_forwards_case.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

import '../../domain/entity/forward_removal.dart';
import '../../domain/use_case/inbox_case.dart';

/// Takes an item off the screen at once; the result puts it back.
typedef TakeOut = VoidCallback Function();

/// A question that stays up until it is answered, closed or withdrawn.
typedef QuietQuestion = ({
  String text,
  List<SnackBarChoice> actions,
  SnackBarChoice? link,
  VoidCallback? onClose,
});

/// Something to press after a removal; returns what to show next.
typedef _FollowUp = ({String label, Future<VoidCallback?> Function() act});

/// All messages of Activity about removed forwards and quiet people, so that
/// they never cover one another.
///
/// It tells three apart: what follows a removal («Not for me», «Less from»,
/// Undo), the confirmation that somebody is quiet now, whose Undo is about
/// that alone, and a quiet offer, which gives way to the other two and stays
/// in Activity for as long as it is open.
@lazySingleton
class ActivityFeedbackHost {
  ActivityFeedbackHost(this._inbox, this._quiet, this._effects, this._logger);

  final InboxCase _inbox;
  final QuietForwardsCase _quiet;
  final UiEffectPort _effects;
  final Logger _logger;

  /// The message that is up or whose action is being carried out.
  Object? _current;

  /// Items whose removal the server has not answered yet.
  final _removing = <String>{};

  /// The quiet offer that is open, whether or not something else is up.
  QuietQuestion? _offer;

  final _question = ValueNotifier<QuietQuestion?>(null);

  /// The quiet offer to show now; null while something else is up.
  ValueListenable<QuietQuestion?> get question => _question;

  /// Removes a forwarded item and offers what can be done about it.
  ///
  /// [takeOut] hides the item before the server answers. [reload] reads what
  /// the server then has; it is asked again after an Undo.
  Future<void> removeForward({
    required String beaconId,
    required TakeOut takeOut,
    required Future<void> Function() reload,
    String? privateNote,
  }) async {
    // A second tap can come before the first has redrawn the screen.
    if (!_removing.add(beaconId)) return;
    _updateQuestion();
    final putBack = takeOut();
    final ForwardRemoval removal;
    try {
      removal = await _inbox.removeForward(
        beaconId: beaconId,
        privateNote: privateNote,
      );
    } on Object catch (error) {
      putBack();
      _effects.emit(ShowError(error));
      _removing.remove(beaconId);
      _updateQuestion();
      return;
    }
    _removing.remove(beaconId);
    if (removal.decisionId case final decisionId?) {
      _offerFollowUps(
        (l10n) => l10n.forwardRemovedMessage,
        decisionId: decisionId,
        forwarders: removal.forwarders,
        putBack: putBack,
        reload: reload,
      );
    }
    _updateQuestion();
    await reload();
  }

  /// Asks a question that is not about a removal, whenever nothing else is up.
  /// It replaces the one asked before; the result is for [withdrawQuiet].
  QuietQuestion offerQuiet({
    required String text,
    required List<SnackBarChoice> actions,
    SnackBarChoice? link,
    VoidCallback? onClose,
  }) {
    final offer = (text: text, actions: actions, link: link, onClose: onClose);
    _offer = offer;
    _updateQuestion();
    return offer;
  }

  /// Takes back [offer], unless another one has replaced it.
  void withdrawQuiet(QuietQuestion offer) {
    if (_offer != offer) return;
    _offer = null;
    _updateQuestion();
  }

  void _updateQuestion() =>
      _question.value = _current == null && _removing.isEmpty ? _offer : null;

  void _offerFollowUps(
    String Function(L10n l10n) text, {
    required String decisionId,
    required List<ForwardRemovalPerson> forwarders,
    required VoidCallback putBack,
    required Future<void> Function() reload,
    bool canUpgrade = true,
  }) {
    VoidCallback again(
      String Function(L10n l10n) text, {
      required bool canUpgrade,
    }) =>
        () => _offerFollowUps(
          text,
          decisionId: decisionId,
          forwarders: forwarders,
          putBack: putBack,
          reload: reload,
          canUpgrade: canUpgrade,
        );

    Future<VoidCallback?> notForMe() async {
      final marked = await _inbox.markNotForMe(decisionId: decisionId);
      if (marked.applied) {
        return again((l10n) => l10n.forwardNotForMeMessage, canUpgrade: false);
      }
      unawaited(reload());
      return () => _showNotice((l10n) => l10n.errorGenericAction);
    }

    Future<VoidCallback?> undo() async {
      final undone = await _inbox.undoForwardRemoval(decisionId: decisionId);
      if (undone.applied) putBack();
      unawaited(reload());
      return undone.applied ? null : _showUndoRefused;
    }

    _show(
      text,
      (l10n) => [
        if (canUpgrade) (label: l10n.forwardNotForMe, act: notForMe),
        // Only the server knows everybody who forwarded the item.
        if (forwarders case [final person] when person.displayName.isNotEmpty)
          (
            label: l10n.forwardLessFrom(person.displayName),
            act: () => _quietSender(person),
          ),
        (label: l10n.peopleTagsUndo, act: undo),
      ],
      // The removal still stands, and so does everything offered about it.
      onFailed: again(
        (l10n) => l10n.errorGenericAction,
        canUpgrade: canUpgrade,
      ),
    );
  }

  Future<VoidCallback?> _quietSender(ForwardRemovalPerson person) async {
    final changeId = await _quiet.quietSender(senderId: person.id);
    return () => _confirmQuiet(
      (l10n) => l10n.forwardLessFromMessage(person.displayName),
      changeId: changeId,
    );
  }

  void _confirmQuiet(
    String Function(L10n l10n) text, {
    required String? changeId,
  }) => _show(
    text,
    (l10n) => [
      if (changeId != null)
        (
          label: l10n.peopleTagsUndo,
          act: () async => await _quiet.undoQuietSender(changeId: changeId)
              ? null
              : _showUndoRefused,
        ),
    ],
    onFailed: () =>
        _confirmQuiet((l10n) => l10n.errorGenericAction, changeId: changeId),
  );

  void _showUndoRefused() =>
      _showNotice((l10n) => l10n.inboxDismissAllUndoFailed);

  void _showNotice(String Function(L10n l10n) text) =>
      _show(text, (_) => const []);

  /// Replaces whatever is up. Offers wait until the message is gone and its
  /// action, if one was pressed, is done.
  ///
  /// What an action returns is shown next, or [onFailed] when it could not be
  /// carried out; neither if another message has come up meanwhile.
  void _show(
    String Function(L10n l10n) text,
    List<_FollowUp> Function(L10n l10n) followUps, {
    VoidCallback? onFailed,
  }) {
    final messenger = resolveSnackBarMessenger(null);
    final l10n = messenger == null ? null : L10n.of(messenger.context);
    if (messenger == null || l10n == null) return;
    final shown = _current = Object();
    _updateQuestion();
    var acting = false;
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar;

    Future<void> carryOut(_FollowUp followUp) async {
      acting = true;
      VoidCallback? next;
      try {
        next = await followUp.act();
      } on Object catch (error, stackTrace) {
        _logger.warning('Activity feedback action failed', error, stackTrace);
        next = onFailed;
      }
      if (_current == shown) next?.call();
      await bar.closed;
      _release(shown);
    }

    messenger.clearSnackBars();
    bar = showChoicesSnackBar(
      messenger,
      text: text(l10n),
      choices: [
        for (final followUp in followUps(l10n))
          (
            label: followUp.label,
            onPressed: () => unawaited(carryOut(followUp)),
          ),
      ],
    );
    unawaited(
      bar.closed.then((_) {
        if (!acting) _release(shown);
      }),
    );
  }

  void _release(Object shown) {
    if (_current != shown) return;
    _current = null;
    _updateQuestion();
  }
}
