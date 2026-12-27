import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/attention/entity/feedback_prompt.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/statement_exception.dart';
import '../../domain/use_case/feedback_prompt_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export '../../domain/use_case/feedback_prompt_case.dart' show FeedbackChoice;

part 'feedback_prompt_cubit.freezed.dart';

/// A card that was put away, and what takes that back.
typedef FeedbackPutAway = ({
  String cardId,
  FeedbackChoice choice,
  String actionId,
});

/// Something that did not work and has to be said.
enum FeedbackPromptNotice {
  /// The server no longer gives the card to this account.
  unavailable,

  /// Nobody knows whether it arrived; it can be tried again.
  failed,
  notUndone,
}

@freezed
abstract class FeedbackPromptState extends StateBase
    with _$FeedbackPromptState {
  const factory FeedbackPromptState({
    @Default(StateIsSuccess()) StateStatus status,

    /// What the open picker shows; null closes it.
    FeedbackPrompt? picker,

    /// The latest choice, until it is undone.
    FeedbackPutAway? putAway,

    /// A choice is on its way.
    @Default(false) bool isSending,

    /// Nobody was told yet.
    FeedbackPromptNotice? notice,
  }) = _FeedbackPromptState;

  const FeedbackPromptState._();
}

/// The picker and the choices of the feedback cards in Activity.
///
/// Which cards there are is up to the feed. Everything here belongs to the
/// signed-in account and goes with it.
class FeedbackPromptCubit extends Cubit<FeedbackPromptState> {
  FeedbackPromptCubit({FeedbackPromptCase? promptCase})
    : _case = promptCase ?? GetIt.I<FeedbackPromptCase>(),
      super(const FeedbackPromptState()) {
    _subscriptions = [
      _case.accountInvalidations.listen((_) {
        _session++;
        _reads++;
        _isOpening = false;
        _keys.clear();
        emit(const FeedbackPromptState());
      }),
      _case.changes.listen((_) => unawaited(_recheckPicker())),
      _case.listedCards.listen(
        // A card that comes back asks for a new choice.
        (listed) => _keys.removeWhere((key, _) => !listed.contains(key.cardId)),
      ),
    ];
  }

  final FeedbackPromptCase _case;
  late final List<StreamSubscription<void>> _subscriptions;

  /// The choices that may not have arrived. Made again, they are the same.
  final _keys = <({String cardId, FeedbackChoice choice}), String>{};

  /// Counts accounts; an answer to an earlier one is ignored.
  int _session = 0;

  /// The latest read of the picker; the answer to an older one is ignored.
  int _reads = 0;
  bool _isOpening = false;

  @override
  Future<void> close() async {
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    return super.close();
  }

  /// Opens the picker of [prompt] with the people the server names now.
  Future<void> open(FeedbackPrompt prompt) async {
    if (_isOpening || state.picker != null) return;
    _isOpening = true;
    final read = ++_reads;
    bool isCurrent() => !isClosed && read == _reads;
    try {
      final current = await _case.read(prompt);
      if (isCurrent()) emit(state.copyWith(picker: current));
    } on StatementGoneException {
      if (!isCurrent()) return;
      emit(state.copyWith(notice: FeedbackPromptNotice.unavailable));
      unawaited(_case.refreshActivity());
    } on Object catch (error, stackTrace) {
      if (!isCurrent()) return;
      addError(error, stackTrace);
      emit(state.copyWith(notice: FeedbackPromptNotice.failed));
    } finally {
      if (read == _reads) _isOpening = false;
    }
  }

  /// The picker was closed; that is no choice.
  void closePicker() {
    if (!isClosed) emit(state.copyWith(picker: null));
  }

  Future<void> _recheckPicker() async {
    final open = state.picker;
    if (open == null) return;
    final read = ++_reads;
    bool isCurrent() =>
        !isClosed && read == _reads && state.picker?.cardId == open.cardId;
    try {
      final current = await _case.read(open);
      if (isCurrent()) emit(state.copyWith(picker: current));
    } on StatementGoneException {
      if (!isCurrent()) return;
      closePicker();
      unawaited(_case.refreshActivity());
    } on Object catch (error, stackTrace) {
      // Not an answer about the card, so the picker stays.
      if (!isClosed) addError(error, stackTrace);
    }
  }

  /// Puts the card away. Only another call sends it again.
  Future<void> putAway(String cardId, FeedbackChoice choice) async {
    if (state.isSending) return;
    final session = _session;
    bool isCurrent() => !isClosed && session == _session;
    final key = (cardId: cardId, choice: choice);
    final actionKey = _keys[key] ??= _case.newActionKey();
    emit(state.copyWith(isSending: true));
    try {
      final actionId = await _case.putAway(
        cardId,
        choice,
        actionKey: actionKey,
      );
      if (!isCurrent()) return;
      _keys.remove(key);
      await _case.refreshActivity();
      if (!isCurrent()) return;
      emit(
        state.copyWith(
          isSending: false,
          picker: null,
          putAway: (cardId: cardId, choice: choice, actionId: actionId),
        ),
      );
    } on StatementGoneException {
      if (!isCurrent()) return;
      _keys.remove(key);
      emit(
        state.copyWith(
          isSending: false,
          picker: null,
          notice: FeedbackPromptNotice.unavailable,
        ),
      );
      unawaited(_case.refreshActivity());
    } on Object catch (error, stackTrace) {
      if (!isCurrent()) return;
      addError(error, stackTrace);
      emit(
        state.copyWith(isSending: false, notice: FeedbackPromptNotice.failed),
      );
    }
  }

  /// Takes back [choice], once, if it is still the latest.
  Future<void> undo(FeedbackPutAway choice) async {
    if (isClosed || state.putAway != choice) return;
    final session = _session;
    emit(state.copyWith(putAway: null));
    var undone = false;
    try {
      undone = await _case.undo(
        cardId: choice.cardId,
        actionId: choice.actionId,
      );
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
    }
    if (isClosed || session != _session) return;
    if (!undone) {
      emit(state.copyWith(notice: FeedbackPromptNotice.notUndone));
    }
    await _case.refreshActivity();
  }

  void noticeShown() {
    if (!isClosed) emit(state.copyWith(notice: null));
  }
}
