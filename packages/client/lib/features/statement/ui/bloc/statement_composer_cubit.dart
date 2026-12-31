import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura_root/consts.dart';

import '../../domain/entity/statement.dart';
import '../../domain/statement_exception.dart';
import '../../domain/use_case/statement_session_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

part 'statement_composer_cubit.freezed.dart';

enum StatementComposerStage {
  editing,
  sending,

  /// Not sent; the same text and link can be sent again.
  failed,
  limitReached,

  /// Not sent, because of the link, which has been cleared.
  linkRefused,

  /// Not sent, because the wording it was to replace is no longer current.
  /// Sending cannot help any more; the text stays to be copied.
  stale,
  sent,

  /// The account the text was written for is no longer signed in.
  abandoned,
}

@freezed
abstract class StatementComposerState extends StateBase
    with _$StatementComposerState {
  const factory StatementComposerState({
    @Default(StateIsSuccess()) StateStatus status,
    @Default('') String text,
    StatementRequest? request,
    @Default(StatementComposerStage.editing) StatementComposerStage stage,
  }) = _StatementComposerState;

  const StatementComposerState._();

  bool get isSending => stage == StatementComposerStage.sending;

  /// The server counts characters as code points.
  bool get canSend =>
      switch (stage) {
        StatementComposerStage.editing ||
        StatementComposerStage.failed ||
        StatementComposerStage.limitReached ||
        StatementComposerStage.linkRefused => true,
        StatementComposerStage.sending ||
        StatementComposerStage.stale ||
        StatementComposerStage.sent ||
        StatementComposerStage.abandoned => false,
      } &&
      text.trim().isNotEmpty &&
      text.runes.length <= kDescriptionMaxLength;
}

/// One statement about [subjectId] or, without it, about its author: a new one
/// or, with a [base], new wording for that one. A new one may start with a
/// linked Request.
class StatementComposerCubit extends Cubit<StatementComposerState> {
  StatementComposerCubit({
    required this.subjectId,
    this.base,
    StatementRequest? request,
    StatementSessionCase? session,
  }) : _session = session ?? GetIt.I<StatementSessionCase>(),
       super(
         base == null
             ? StatementComposerState(request: request)
             : StatementComposerState(text: base.text, request: base.request),
       ) {
    _accountSub = _session.accountInvalidations.listen(
      (_) => emit(
        const StatementComposerState(stage: StatementComposerStage.abandoned),
      ),
    );
  }

  final String? subjectId;
  final OwnStatement? base;
  final StatementSessionCase _session;
  late final StreamSubscription<String> _accountSub;

  /// What was last sent. Sent again unchanged, it is the same submission.
  StatementSubmission? _submission;

  @override
  Future<void> close() async {
    await _accountSub.cancel();
    return super.close();
  }

  /// Whether closing would lose something. A chosen link alone is no loss in
  /// a new statement, but it is a change to an existing one.
  bool get isDirty => switch (base) {
    null => state.text.isNotEmpty,
    final base => state.text != base.text || state.request != base.request,
  };

  StatementComposerStage get _stageAfterEdit =>
      state.stage == StatementComposerStage.stale
      ? StatementComposerStage.stale
      : StatementComposerStage.editing;

  void setText(String text) {
    if (text == state.text) return;
    emit(state.copyWith(text: text, stage: _stageAfterEdit));
  }

  void setRequest(StatementRequest? request) {
    if (request == state.request) return;
    emit(state.copyWith(request: request, stage: _stageAfterEdit));
  }

  /// Sends once; only another call sends again.
  Future<void> send() async {
    if (!state.canSend) return;
    final (text, requestId) = (state.text, state.request?.id);
    final previous = _submission;
    final submission =
        previous != null &&
            previous.text == text &&
            previous.requestId == requestId
        ? previous
        : _session.newSubmission(
            subjectId: subjectId,
            text: text,
            requestId: requestId,
            base: base,
          );
    _submission = submission;
    emit(state.copyWith(stage: StatementComposerStage.sending));
    try {
      await _session.submit(submission);
      _finish(state.copyWith(stage: StatementComposerStage.sent));
    } on StatementLimitReachedException {
      _finish(state.copyWith(stage: StatementComposerStage.limitReached));
    } on StatementLinkRefusedException {
      _finish(
        state.copyWith(
          request: null,
          stage: StatementComposerStage.linkRefused,
        ),
      );
    } on StatementRevisionStaleException {
      _finish(state.copyWith(stage: StatementComposerStage.stale));
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      _finish(state.copyWith(stage: StatementComposerStage.failed));
    }
  }

  /// The answer matters only while the composer still waits for it.
  void _finish(StatementComposerState next) {
    if (!isClosed && state.isSending) emit(next);
  }
}
