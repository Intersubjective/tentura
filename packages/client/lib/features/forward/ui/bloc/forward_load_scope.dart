import 'dart:async';

import 'package:tentura/consts.dart';

/// Bounds required picker reads only while their cubit is alive.
final class ForwardLoadScope {
  final _pending = <Completer<Null>>{};
  bool _isClosed = false;

  /// Race disposal *inside* the timeout so closing the picker cancels the
  /// timer even if the underlying read never completes.
  Future<T?> wait<T extends Object>(Future<T> read) async {
    final closed = Completer<Null>();
    if (_isClosed) closed.complete();
    _pending.add(closed);
    try {
      return await Future.any<T?>([
        read,
        closed.future,
      ]).timeout(const Duration(seconds: kRequestTimeout));
    } finally {
      _pending.remove(closed);
    }
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    for (final closed in _pending) {
      closed.complete();
    }
  }
}
