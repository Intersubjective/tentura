import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/use_case/profile_statements_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

part 'statement_detail_cubit.freezed.dart';

enum StatementReportStatus { idle, sending, sent, failed }

@freezed
abstract class StatementDetailState extends StateBase
    with _$StatementDetailState {
  const factory StatementDetailState({
    @Default(StateIsLoading()) StateStatus status,

    /// Null while loading and when the server would not give the statement.
    ProfileStatement? statement,
    @Default(StatementReportStatus.idle) StatementReportStatus report,
  }) = _StatementDetailState;

  const StatementDetailState._();
}

/// One revision as the server gives it now. Whether it is still visible
/// afterwards is for the list it was opened from to say.
class StatementDetailCubit extends Cubit<StatementDetailState> {
  StatementDetailCubit({
    required this._revisionId,
    required this._subjectId,
    required this._onRefused,
    ProfileStatementsCase? profileStatementsCase,
  }) : _case = profileStatementsCase ?? GetIt.I<ProfileStatementsCase>(),
       super(const StatementDetailState()) {
    unawaited(_fetch());
  }

  final String _revisionId;
  final String _subjectId;

  /// The statement could not be read, so the list behind may be out of date.
  final void Function() _onRefused;
  final ProfileStatementsCase _case;

  Future<void> _fetch() async {
    try {
      final statement = await _case.detail(
        _revisionId,
        subjectId: _subjectId,
      );
      if (isClosed) return;
      emit(
        StatementDetailState(
          status: const StateIsSuccess(),
          statement: statement,
        ),
      );
    } on Object catch (e, stackTrace) {
      if (isClosed) return;
      addError(e, stackTrace);
      emit(const StatementDetailState(status: StateIsSuccess()));
      _onRefused();
    }
  }

  /// Sends one report; only another call sends it again.
  Future<void> report() async {
    if (state.report == StatementReportStatus.sending) return;
    emit(state.copyWith(report: StatementReportStatus.sending));
    try {
      await _case.report(_revisionId);
      if (isClosed) return;
      emit(state.copyWith(report: StatementReportStatus.sent));
    } on Object catch (e, stackTrace) {
      if (isClosed) return;
      addError(e, stackTrace);
      emit(state.copyWith(report: StatementReportStatus.failed));
    }
  }
}
