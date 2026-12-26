import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/features/profile_view/ui/bloc/statement_detail_cubit.dart'
    show StatementReportStatus;
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/statement_exception.dart';
import '../../domain/use_case/statement_activity_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'package:tentura/domain/attention/entity/attention_receipt.dart'
    show StatementNotice, StatementNoticeKind;
export 'package:tentura/features/profile_view/ui/bloc/statement_detail_cubit.dart'
    show StatementReportStatus;

export '../../domain/use_case/statement_activity_case.dart'
    show
        OpenedStatement,
        OpenedStatementResponse,
        OpenedStatementReview,
        StatementNoticeCard;

part 'statement_activity_cubit.freezed.dart';

@freezed
abstract class StatementActivityState extends StateBase
    with _$StatementActivityState {
  const factory StatementActivityState({
    @Default(StateIsSuccess()) StateStatus status,

    /// Only notices whose content the server gives to this account.
    @Default(<StatementNotice, StatementNoticeCard>{})
    Map<StatementNotice, StatementNoticeCard> cards,

    /// What the open surface shows; null closes it.
    OpenedStatement? opened,

    /// How reporting the note in [opened] went.
    @Default(StatementReportStatus.idle) StatementReportStatus report,

    /// The last one asked for could not be opened, and nobody was told yet.
    @Default(false) bool isRefused,
  }) = _StatementActivityState;

  const StatementActivityState._();
}

/// The statement cards of Activity and the one that is open.
///
/// Everything here is private to the signed-in account: it is read again
/// whenever access may have changed, and dropped as soon as it is refused or
/// the account changes.
class StatementActivityCubit extends Cubit<StatementActivityState> {
  StatementActivityCubit({StatementActivityCase? activityCase})
    : _case = activityCase ?? GetIt.I<StatementActivityCase>(),
      super(const StatementActivityState()) {
    _subscriptions = [
      _case.accountInvalidations.listen((_) {
        _cardReads++;
        _openReads++;
        _rechecks++;
        _opening = null;
        emit(const StatementActivityState());
      }),
      _case.notices.listen(_onNotices),
      _case.accessChanges.listen((_) {
        unawaited(refresh());
        unawaited(_recheckOpened());
      }),
    ];
  }

  final StatementActivityCase _case;
  late final List<StreamSubscription<void>> _subscriptions;

  Set<StatementNotice> _notices = const {};

  /// The latest read of each kind; the answer to an older one is ignored.
  int _cardReads = 0;
  int _openReads = 0;
  int _rechecks = 0;

  /// What the latest [open] is still reading.
  StatementNotice? _opening;

  @override
  Future<void> close() async {
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    return super.close();
  }

  void _onNotices(Set<StatementNotice> notices) {
    _notices = notices;
    // What left Activity goes at once; what came has to be read first.
    if (!state.cards.keys.every(notices.contains)) {
      emit(
        state.copyWith(
          cards: {
            for (final MapEntry(:key, :value) in state.cards.entries)
              if (notices.contains(key)) key: value,
          },
        ),
      );
    }
    unawaited(refresh());
  }

  /// Reads the cards again.
  Future<void> refresh() async {
    final read = ++_cardReads;
    if (_notices.isEmpty) return;
    try {
      final cards = await _case.cards(_notices, previous: state.cards);
      if (isClosed || read != _cardReads) return;
      emit(state.copyWith(cards: cards));
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
    }
  }

  /// Opens [notice] with what the server gives for it now.
  Future<void> open(StatementNotice notice) async {
    if (_opening == notice) return;
    _opening = notice;
    final read = ++_openReads;
    try {
      final opened = await _case.open(notice);
      if (isClosed || read != _openReads) return;
      emit(
        state.copyWith(
          opened: opened,
          report: StatementReportStatus.idle,
          isRefused: false,
        ),
      );
    } on Object catch (error, stackTrace) {
      if (isClosed || read != _openReads) return;
      if (error is! StatementGoneException) addError(error, stackTrace);
      emit(state.copyWith(opened: null, isRefused: true));
      unawaited(refresh());
    } finally {
      if (read == _openReads) _opening = null;
    }
  }

  /// The surface was closed.
  void closeOpened() {
    if (!isClosed) emit(state.copyWith(opened: null));
  }

  void refusalShown() => emit(state.copyWith(isRefused: false));

  Future<void> _recheckOpened() async {
    final notice = state.opened?.notice;
    if (notice == null) return;
    final recheck = ++_rechecks;
    bool isCurrent() =>
        !isClosed && recheck == _rechecks && state.opened?.notice == notice;
    try {
      final opened = await _case.open(notice);
      if (isCurrent()) emit(state.copyWith(opened: opened));
    } on StatementGoneException {
      if (isCurrent()) emit(state.copyWith(opened: null));
    } on Object catch (error, stackTrace) {
      // Not an answer about access, so what is open stays.
      if (!isClosed) addError(error, stackTrace);
    }
  }

  /// Sends one report of the open note; only another call sends it again.
  Future<void> reportNote() async {
    final opened = state.opened;
    if (opened is! OpenedStatementResponse ||
        state.report == StatementReportStatus.sending ||
        state.report == StatementReportStatus.sent) {
      return;
    }
    emit(state.copyWith(report: StatementReportStatus.sending));
    StatementReportStatus result;
    try {
      await _case.reportResponse(opened.response);
      result = StatementReportStatus.sent;
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
      result = StatementReportStatus.failed;
    }
    // Another one may be open by now.
    if (isClosed || state.opened?.notice != opened.notice) return;
    emit(state.copyWith(report: result));
  }
}
