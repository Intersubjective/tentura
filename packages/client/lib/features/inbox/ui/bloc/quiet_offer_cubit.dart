import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/ui/bloc/reload_when_online.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/use_case/inbox_case.dart';
import '../../domain/use_case/quiet_offers_case.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

/// The question about quiet forwards that is asked now; null when none is.
class QuietOfferCubit extends Cubit<NamedQuietOffer?> {
  QuietOfferCubit() : super(null) {
    void reload(void _) => unawaited(refresh());
    _subscriptions = [
      _case.accountChanges.listen((_) => reask()),
      _case.changes.listen(reload),
      // Removing a forward can lead to an offer, and an Undo can withdraw it.
      _inboxCase.localMutations.listen(reload),
      _inboxCase.catchUps.listen(reload),
    ];
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () => _lastRefreshFailed,
      reload: () => unawaited(refresh()),
    );
    unawaited(refresh());
  }

  final _case = GetIt.I<QuietOffersCase>();
  final _inboxCase = GetIt.I<InboxCase>();
  late final List<StreamSubscription<void>> _subscriptions;
  late final ReloadWhenOnline _reloadWhenOnline;

  Future<void>? _reading;
  var _refreshWanted = false;
  var _lastRefreshFailed = false;
  var _answering = false;

  @override
  Future<void> close() async {
    await _reloadWhenOnline.close();
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    return super.close();
  }

  /// Asks again only after a new read: the automatic setting, or the account,
  /// may have changed, and then the question is out of place.
  void reask() {
    if (isClosed) return;
    emit(null);
    unawaited(refresh());
  }

  Future<void> refresh() {
    _refreshWanted = true;
    return _reading ??= _read();
  }

  Future<void> accept(NamedQuietOffer offer) => _answer(offer, _case.accept);

  Future<void> decline(NamedQuietOffer offer) => _answer(offer, _case.decline);

  /// Closing is no answer: the server still has the offer.
  void dismiss(NamedQuietOffer offer) {
    _case.close(offer.id);
    _finish(offer);
  }

  Future<void> _answer(
    NamedQuietOffer offer,
    Future<void> Function(String offerId) send,
  ) async {
    // A second tap can come before the first has redrawn the screen.
    if (_answering || state?.id != offer.id) return;
    _answering = true;
    try {
      await send(offer.id);
    } on Object catch (error) {
      GetIt.I<UiEffectPort>().emit(ShowError(error));
      return;
    } finally {
      _answering = false;
    }
    _finish(offer);
  }

  void _finish(NamedQuietOffer offer) {
    if (isClosed) return;
    if (state?.id == offer.id) emit(null);
    unawaited(refresh());
  }

  /// Reads one after another: what was read before the last [refresh] was
  /// asked for may be out of date and is not shown.
  Future<void> _read() async {
    try {
      while (!isClosed && _refreshWanted) {
        _refreshWanted = false;
        try {
          final offer = await _case.nextOffer();
          _lastRefreshFailed = false;
          if (!isClosed && !_refreshWanted) emit(offer);
        } on Object catch (error, stackTrace) {
          _lastRefreshFailed = true;
          // What is shown stays.
          if (!isClosed) addError(error, stackTrace);
        }
      }
    } finally {
      _reading = null;
    }
  }
}
