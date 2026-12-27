import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import 'add_to_tag_sheet.dart';

/// "Add to tag…", shared by the person menu and the profile's own menu.
PopupMenuEntry<void> addToTagMenuEntry(
  BuildContext context, {
  required String personId,
}) => PopupMenuItem<void>(
  onTap: () => unawaited(showAddToTagSheet(context, personId: personId)),
  child: TenturaMenuItemLabel(
    icon: Icons.new_label_outlined,
    label: L10n.of(context)!.peopleTagsAddToTag,
  ),
);

/// The person menu's entries: [leading] ones (e.g. "Profile"), then
/// "Add to tag…" for [personId] unless [canTag] is false (the viewer's own
/// row, or tags are off).
List<PopupMenuEntry<void>> personMenuEntries(
  BuildContext context, {
  required String personId,
  bool canTag = true,
  List<PopupMenuEntry<void>> leading = const [],
  List<PopupMenuEntry<void>> trailing = const [],
}) => [
  ...leading,
  if (canTag) addToTagMenuEntry(context, personId: personId),
  ...trailing,
];

/// The visible overflow button of a person's row; opens the person menu.
class PersonMenuButton extends StatelessWidget {
  const PersonMenuButton({
    required this.personId,
    this.canTag = true,
    this.leading = const [],
    this.trailing = const [],
    super.key,
  });

  final String personId;

  final bool canTag;

  final List<PopupMenuEntry<void>> leading;

  final List<PopupMenuEntry<void>> trailing;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.more_vert),
    tooltip: MaterialLocalizations.of(context).showMenuTooltip,
    onPressed: () => unawaited(
      showAnchoredPopupMenu<void>(
        anchorContext: context,
        sheetTitle: L10n.of(context)!.beaconHudOverflowMore,
        items: personMenuEntries(
          context,
          personId: personId,
          canTag: canTag,
          leading: leading,
          trailing: trailing,
        ),
      ),
    ),
  );
}

/// Opens the person menu of [personId] on a touch long press or a mouse
/// secondary tap anywhere on [child]. A plain tap is left to [child].
/// With [enabled] false it adds nothing.
class PersonMenuGestures extends StatelessWidget {
  const PersonMenuGestures({
    required this.enabled,
    required this.personId,
    required this.child,
    this.canTag = true,
    this.leading = const [],
    this.trailing = const [],
    super.key,
  });

  final bool enabled;

  final String personId;

  final bool canTag;

  final List<PopupMenuEntry<void>> leading;

  final List<PopupMenuEntry<void>> trailing;

  final Widget child;

  static const _touchOrStylus = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
  };

  void _showMenuAt(
    BuildContext context,
    Offset globalPosition, {
    PointerDeviceKind? pointerDeviceKind,
  }) {
    unawaited(
      showPointerPopupMenu<void>(
        context: context,
        globalPosition: globalPosition,
        pointerDeviceKind: pointerDeviceKind,
        sheetTitle: L10n.of(context)!.beaconHudOverflowMore,
        items: personMenuEntries(
          context,
          personId: personId,
          canTag: canTag,
          leading: leading,
          trailing: trailing,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.deferToChild,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                supportedDevices: _touchOrStylus,
              ),
              (r) => r
                ..onLongPressStart = (details) => _showMenuAt(
                  context,
                  details.globalPosition,
                  pointerDeviceKind: PointerDeviceKind.touch,
                ),
            ),
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              TapGestureRecognizer.new,
              (r) => r
                ..onSecondaryTapUp = (details) => _showMenuAt(
                  context,
                  details.globalPosition,
                  pointerDeviceKind: details.kind,
                ),
            ),
      },
      child: child,
    );
  }
}
