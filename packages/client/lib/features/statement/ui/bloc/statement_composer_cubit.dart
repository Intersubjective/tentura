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

  /// Not sent, because of the link, which has been cleared.
  linkRefused,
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
        StatementComposerStage.linkRefused => true,
        StatementComposerStage.sending ||
        StatementComposerStage.sent ||
        StatementComposerStage.abandoned => false,
      } &&
      text.trim().isNotEmpty &&
      text.runes.length <= kDescriptionMaxLength;
}

/// One new statement, about [subjectId] or, without it, about its author.
class StatementComposerCubit extends Cubit<StatementComposerState> {
  StatementComposerCubit({
    required this.subjectId,
    StatementSessionCase? session,
  }) : _session = session ?? GetIt.I<StatementSessionCase>(),
       super(const StatementComposerState()) {
    _accountSub = _session.accountInvalidations.listen(
      (_) => emit(
        const StatementComposerState(stage: StatementComposerStage.abandoned),
      ),
    );
  }

  final String? subjectId;
  final StatementSessionCase _session;
  late final StreamSubscription<String> _accountSub;

  /// What was last sent. Sent again unchanged, it is the same submission.
  StatementSubmission? _submission;

  @override
  Future<void> close() async {
    await _accountSub.cancel();
    return super.close();
  }

  void setText(String text) {
    if (text == state.text) return;
    emit(state.copyWith(text: text, stage: StatementComposerStage.editing));
  }

  void setRequest(StatementRequest? request) {
    if (request == state.request) return;
    emit(
      state.copyWith(request: request, stage: StatementComposerStage.editing),
    );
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
          );
    _submission = submission;
    emit(state.copyWith(stage: StatementComposerStage.sending));
    try {
      await _session.submit(submission);
      _finish(state.copyWith(stage: StatementComposerStage.sent));
    } on StatementLinkRefusedException {
      _finish(
        state.copyWith(
          request: null,
          stage: StatementComposerStage.linkRefused,
        ),
      );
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
