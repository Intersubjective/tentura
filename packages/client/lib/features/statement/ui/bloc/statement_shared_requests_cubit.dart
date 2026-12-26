import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/statement.dart';
import '../../domain/use_case/statement_session_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

part 'statement_shared_requests_cubit.freezed.dart';

@freezed
abstract class StatementSharedRequestsState extends StateBase
    with _$StatementSharedRequestsState {
  const factory StatementSharedRequestsState({
    @Default(StateIsLoading()) StateStatus status,

    /// Null while loading and when they could not be read.
    List<StatementRequest>? requests,
  }) = _StatementSharedRequestsState;

  const StatementSharedRequestsState._();
}

/// The Requests that a statement about one person can link to.
class StatementSharedRequestsCubit extends Cubit<StatementSharedRequestsState> {
  StatementSharedRequestsCubit({
    required this._subjectId,
    StatementSessionCase? session,
  }) : _session = session ?? GetIt.I<StatementSessionCase>(),
       super(const StatementSharedRequestsState()) {
    unawaited(fetch());
  }

  final String _subjectId;
  final StatementSessionCase _session;

  Future<void> fetch() async {
    emit(const StatementSharedRequestsState());
    List<StatementRequest>? requests;
    try {
      requests = await _session.sharedRequests(subjectId: _subjectId);
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
    }
    if (isClosed) return;
    emit(
      StatementSharedRequestsState(
        status: StateStatus.isSuccess,
        requests: requests,
      ),
    );
  }
}
