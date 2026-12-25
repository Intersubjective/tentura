import 'package:flutter/gestures.dart';

/// Tells a mouse that really moves from the hover a browser synthesises where
/// a finger touched.
///
/// Shared by all message bubbles: the hover may land on another bubble than the
/// touch did, and once the chat scrolls or a sheet closes the framework reports
/// the same resting mouse again to whatever bubble is under it by then.
abstract final class TouchHoverEcho {
  static int _users = 0;
  static ({Offset position, Duration timeStamp})? _lastTouch;

  static void attach() {
    if (_users++ == 0) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    }
  }

  static void detach() {
    if (--_users == 0) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
      _lastTouch = null;
    }
  }

  /// Whether [mouse] is no newer than the last touch, or still rests on it.
  static bool matches(PointerEvent mouse) {
    final touch = _lastTouch;
    return touch != null &&
        (mouse.timeStamp < touch.timeStamp ||
            (mouse.position - touch.position).distance <= kTouchSlop);
  }

  static void _onPointer(PointerEvent event) {
    // The framework's own cancel, sent when a sheet opens over a held finger,
    // carries neither a position nor a time.
    if (event is PointerCancelEvent) return;
    if (event.kind == PointerDeviceKind.touch) {
      _lastTouch = (position: event.position, timeStamp: event.timeStamp);
    } else if (event is PointerHoverEvent &&
        event.kind == PointerDeviceKind.mouse &&
        !matches(event)) {
      // The mouse is in use again, so the touch point is an ordinary place.
      _lastTouch = null;
    }
  }
}
