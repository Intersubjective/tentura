import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Extends the adaptive sheet's Escape handling to dialogs and supplies a
/// closed focus loop for modal panels. Inline panels keep their host's
/// dismissal action; unlike sheets, there is no route to pop.
class TenturaModalKeyboard extends StatefulWidget {
  const TenturaModalKeyboard({
    required this.child,
    this.focusOnOpen = false,
    this.escapeCancels = false,
    super.key,
  }) : _inline = false;

  const TenturaModalKeyboard.inline({
    required this.child,
    required this.focusOnOpen,
    super.key,
  }) : _inline = true,
       escapeCancels = false;

  final Widget child;
  final bool focusOnOpen;

  /// Confirmations can cancel with Escape even on platforms where clicking
  /// their barrier is intentionally not a dismissal gesture.
  final bool escapeCancels;
  final bool _inline;

  @override
  State<TenturaModalKeyboard> createState() => _TenturaModalKeyboardState();
}

class _TenturaModalKeyboardState extends State<TenturaModalKeyboard> {
  ModalRoute<Object?>? _route;
  FocusNode? _inlineOpener;
  final _scope = FocusScopeNode(debugLabel: 'Tentura modal');

  @override
  void initState() {
    super.initState();
    if (widget._inline) {
      if (widget.focusOnOpen) {
        _inlineOpener = FocusManager.instance.primaryFocus;
      }
    } else {
      HardwareKeyboard.instance.addHandler(_onKey);
    }
    if (widget.focusOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (_route?.isCurrent ?? true) && !_scope.hasFocus) {
          _scope.nextFocus();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    if (widget._inline) {
      if (_inlineOpener case final opener?) {
        final route = _route;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (route?.isCurrent ?? true) restoreTenturaModalFocus(opener);
        });
      }
    } else {
      HardwareKeyboard.instance.removeHandler(_onKey);
    }
    _scope.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (FocusScope.of(context, createDependency: false).hasFocus) {
      return false;
    }
    return _dismissOnEscape(event);
  }

  bool _dismissOnEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        (FocusScope.of(context, createDependency: false).hasFocus &&
            FocusManager.instance.primaryFocus?.context
                    ?.findAncestorStateOfType<EditableTextState>() !=
                null)) {
      return false;
    }
    return _dismiss();
  }

  bool _dismiss() {
    final route = _route;
    final navigator = route?.navigator;
    if (!mounted ||
        route == null ||
        navigator == null ||
        !route.isCurrent ||
        (!route.barrierDismissible && !widget.escapeCancels)) {
      return false;
    }
    // A nested navigator's current route can still be covered by a route
    // pushed on an enclosing navigator.
    var enclosingRoute = ModalRoute.of(navigator.context);
    while (enclosingRoute != null) {
      if (!enclosingRoute.isCurrent) return false;
      final enclosingNavigator = enclosingRoute.navigator;
      if (enclosingNavigator == null) return false;
      enclosingRoute = ModalRoute.of(enclosingNavigator.context);
    }
    navigator.maybePop();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final content = widget._inline || widget.focusOnOpen
        ? FocusScope(node: _scope, child: widget.child)
        : widget.child;
    if (widget._inline) return content;
    return Focus(
      canRequestFocus: false,
      // Descendants such as menus get the first chance to consume Escape.
      onKeyEvent: (_, event) => _dismissOnEscape(event)
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
      // Override the host Scaffold's DismissIntent and the modal default, so
      // focused editors also respect the enclosing navigator's route order.
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              _dismiss();
              return null;
            },
          ),
        },
        child: content,
      ),
    );
  }
}

/// Returns keyboard focus to [trigger] when it is a still-mounted control;
/// without reopening the soft keyboard for a previously focused text field.
void restoreTenturaModalFocus(
  FocusNode? trigger, {
  bool clearIfUnavailable = false,
}) {
  final triggerContext = trigger?.context;
  if (trigger != null &&
      trigger is! FocusScopeNode &&
      triggerContext != null &&
      triggerContext.mounted &&
      trigger.canRequestFocus &&
      triggerContext.findAncestorStateOfType<EditableTextState>() == null) {
    trigger.requestFocus();
    return;
  }
  if (clearIfUnavailable) FocusManager.instance.primaryFocus?.unfocus();
}
