import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/use_case/profile_statements_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export '../../domain/use_case/profile_statements_case.dart'
    show AttributedStatement;

part 'profile_statements_cubit.freezed.dart';

@freezed
abstract class ProfileStatementsState extends StateBase
    with _$ProfileStatementsState {
  const factory ProfileStatementsState({
    @Default(StateIsSuccess()) StateStatus status,
    @Default([]) List<AttributedStatement> statements,
    @Default([]) List<OwnStatement> written,
    Object? loadError,
  }) = _ProfileStatementsState;

  const ProfileStatementsState._();

  bool get hasError => loadError != null;
}

class ProfileStatementsCubit extends Cubit<ProfileStatementsState> {
  ProfileStatementsCubit({
    required this.subjectId,
    ProfileStatementsCase? profileStatementsCase,
  }) : _case = profileStatementsCase ?? GetIt.I<ProfileStatementsCase>(),
       super(const ProfileStatementsState()) {
    _writtenSub = _case
        .writtenAbout(subjectId)
        .listen((rows) => emit(state.copyWith(written: rows)));
    _projectionSub = _case
        .projectionChanges(subjectId)
        .listen((_) => _scheduleSilentFetch(), cancelOnError: false);
    _accountSub = _case.accountInvalidations.listen(_onAccountInvalidated);
    unawaited(fetch());
  }

  final String subjectId;
  final ProfileStatementsCase _case;

  late final StreamSubscription<List<OwnStatement>> _writtenSub;
  late final StreamSubscription<void> _projectionSub;
  late final StreamSubscription<String> _accountSub;
  Timer? _refreshTimer;
  int _fetchSequence = 0;
  bool _signedOut = false;

  static const _refreshDebounce = Duration(milliseconds: 100);

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _writtenSub.cancel();
    await _projectionSub.cancel();
    await _accountSub.cancel();
    return super.close();
  }

  Future<void> fetch({bool showLoading = true}) async {
    final sequence = ++_fetchSequence;
    if (showLoading) {
      emit(state.copyWith(status: StateStatus.isLoading, loadError: null));
    }
    try {
      final statements = await _case.load(subjectId);
      if (isClosed || sequence != _fetchSequence) return;
      emit(
        ProfileStatementsState(written: state.written, statements: statements),
      );
    } catch (e) {
      if (isClosed || sequence != _fetchSequence) return;
      // Earlier statements go too: a refresh runs because access may have
      // changed, so they can no longer be vouched for.
      emit(ProfileStatementsState(written: state.written, loadError: e));
    }
  }

  void _onAccountInvalidated(String accountId) {
    _refreshTimer?.cancel();
    _fetchSequence++;
    _signedOut = accountId.isEmpty;
    emit(const ProfileStatementsState());
    _scheduleSilentFetch();
  }

  void _scheduleSilentFetch() {
    if (isClosed || _signedOut) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(_refreshDebounce, () {
      _refreshTimer = null;
      if (!isClosed) unawaited(fetch(showLoading: false));
    });
  }
}
