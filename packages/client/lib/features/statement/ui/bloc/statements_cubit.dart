import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/statement_exception.dart';
import '../../domain/use_case/statement_management_case.dart';
import '../../domain/use_case/statement_session_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export '../../domain/use_case/statement_management_case.dart'
    show StatementsAboutMe, WrittenStatement;

part 'statements_cubit.freezed.dart';

/// How taking down or reporting a statement ended.
enum StatementActionResult {
  done,

  /// There was nothing left to act on.
  gone,
  failed,
}

@freezed
abstract class StatementsState extends StateBase with _$StatementsState {
  const factory StatementsState({
    @Default(StateIsLoading()) StateStatus status,

    /// Null while loading and when the list could not be read.
    StatementsAboutMe? aboutMe,
    List<WrittenStatement>? written,

    /// One action at a time, so that no press is sent twice.
    @Default(false) bool isActing,

    /// The account the lists belong to is no longer signed in.
    @Default(false) bool isAbandoned,
  }) = _StatementsState;

  const StatementsState._();
}

/// The statements that [_accountId] manages. One cubit serves one account.
class StatementsCubit extends Cubit<StatementsState> {
  StatementsCubit({
    required this._accountId,
    StatementManagementCase? managementCase,
    StatementSessionCase? session,
    ProfileStatementsCase? profileStatementsCase,
  }) : _case = managementCase ?? GetIt.I<StatementManagementCase>(),
       _session = session ?? GetIt.I<StatementSessionCase>(),
       _profileStatements =
           profileStatementsCase ?? GetIt.I<ProfileStatementsCase>(),
       super(const StatementsState()) {
    _changesSub = _case
        .changes(_accountId)
        .listen((_) => unawaited(_read()), cancelOnError: false);
    _accountSub = _session.accountInvalidations.listen((_) {
      _reads++;
      emit(const StatementsState(isAbandoned: true));
    });
    unawaited(_read());
  }

  final String _accountId;
  final StatementManagementCase _case;
  final StatementSessionCase _session;
  final ProfileStatementsCase _profileStatements;
  late final StreamSubscription<void> _changesSub;
  late final StreamSubscription<String> _accountSub;

  /// The latest read; the answer to an older one is ignored.
  int _reads = 0;

  @override
  Future<void> close() async {
    await _changesSub.cancel();
    await _accountSub.cancel();
    return super.close();
  }

  Future<void> retry() {
    emit(state.copyWith(status: StateStatus.isLoading));
    return _read();
  }

  Future<void> _read() async {
    if (state.isAbandoned) return;
    final read = ++_reads;
    final lists = await _case.load(_accountId);
    if (isClosed || read != _reads) return;
    emit(
      state.copyWith(
        status: StateStatus.isSuccess,
        aboutMe: lists.aboutMe,
        written: lists.written,
      ),
    );
  }

  Future<StatementActionResult> withdraw(String statementId) =>
      _act(() => _session.withdraw(statementId: statementId));

  Future<StatementActionResult> remove(String revisionId) =>
      _act(() => _session.remove(revisionId: revisionId));

  Future<StatementActionResult> report(String revisionId) =>
      _act(() => _profileStatements.report(revisionId));

  Future<StatementActionResult> _act(Future<void> Function() action) async {
    emit(state.copyWith(isActing: true));
    try {
      await action();
      return StatementActionResult.done;
    } on StatementGoneException {
      return StatementActionResult.gone;
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      return StatementActionResult.failed;
    } finally {
      if (!isClosed) emit(state.copyWith(isActing: false));
    }
  }
}
