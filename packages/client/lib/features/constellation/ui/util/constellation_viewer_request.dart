import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../domain/use_case/constellation_field_store_case.dart';

/// One-shot navigation can be issued before the Field opens, or while it is
/// unmounted. Stamp it when issued, not when a destination starts listening.
abstract base class ConstellationViewerRequest<T extends Object>
    extends ChangeNotifier
    implements ValueListenable<T?> {
  static WeakReference<ConstellationFieldStoreCase>? _boundStore;

  /// Also support a Field constructed with its own store outside app DI.
  static void bindStore(ConstellationFieldStoreCase store) {
    _boundStore = WeakReference(store);
  }

  static (String, int)? get _viewer {
    final store =
        GetIt.I.maybeGet<ConstellationFieldStoreCase>() ?? _boundStore?.target;
    return store == null ? null : (store.accountId, store.current.generation);
  }

  (String, int)? _owner;
  T? _payload;

  ValueListenable<T?> get pending => this;

  @override
  T? get value => _owner == _viewer ? _payload : null;

  @protected
  void request(T payload) {
    final viewer = _viewer;
    if (_owner == viewer && _payload == payload) return;
    _owner = viewer;
    _payload = payload;
    notifyListeners();
  }

  T? take() {
    if (_payload == null) return null;
    final payload = value;
    _payload = null;
    notifyListeners();
    return payload;
  }
}
