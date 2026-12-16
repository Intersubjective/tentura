import 'dart:js_interop';

@JS('eval')
external JSAny? _evaluate(JSString source);

/// Count the real browser calls made by the private Field history adapter.
/// Flutter also writes router entries; those carry route state, not the
/// same-URL empty-string marker that Field uses for its local sentinel.
final class FieldHistoryProbe {
  FieldHistoryProbe() {
    _evaluate(
      r'''
(() => {
  const h = window.history;
  if (window.__fieldHistory) throw Error('Field history probe already installed');
  const counts = {back: 0, pushState: 0, replaceState: 0};
  const restore = [];
  for (const name of Object.keys(counts)) {
    const original = h[name];
    const property = Object.getOwnPropertyDescriptor(h, name);
    restore.push(() => property ? Object.defineProperty(h, name, property) : delete h[name]);
    h[name] = function(...args) {
      const marker = args[0] === '' && args[2] === window.location.href;
      const result = original.apply(this, args);
      if (name === 'back' || marker) counts[name]++;
      return result;
    };
  }
  window.__fieldHistory = {counts, dispose() {
    for (const undo of restore) undo();
    delete window.__fieldHistory;
  }};
})();
'''
          .toJS,
    );
  }

  int _count(String name) =>
      (_evaluate('window.__fieldHistory.counts.$name'.toJS) as JSNumber)
          .toDartInt;

  int get backInvocationCount => _count('back');
  int get replaceStateInvocationCount => _count('replaceState');
  int get sentinelPushCount => _count('pushState');

  void dispose() {
    _evaluate('window.__fieldHistory.dispose()'.toJS);
  }
}
