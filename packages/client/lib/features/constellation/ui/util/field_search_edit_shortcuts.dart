import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Route undo/redo to the focused search editor, before Field arrangement
/// shortcuts or the browser can consume it.
KeyEventResult handleFieldSearchEditShortcut(
  KeyEvent event,
  TextEditingController controller,
) {
  if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyZ) {
    return KeyEventResult.ignored;
  }
  final keyboard = HardwareKeyboard.instance;
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null ||
      focus.findAncestorWidgetOfExactType<EditableText>()?.controller !=
          controller ||
      !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
      keyboard.isAltPressed) {
    return KeyEventResult.ignored;
  }
  if (keyboard.isShiftPressed) {
    Actions.invoke(
      focus,
      const RedoTextIntent(SelectionChangedCause.keyboard),
    );
  } else {
    Actions.invoke(
      focus,
      const UndoTextIntent(SelectionChangedCause.keyboard),
    );
  }
  return KeyEventResult.handled;
}
