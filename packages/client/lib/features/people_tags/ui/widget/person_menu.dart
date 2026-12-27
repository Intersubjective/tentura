import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/components/tentura_menu_item_label.dart';
import 'package:tentura/features/settings/domain/use_case/quiet_forwards_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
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

/// "Quiet forwards", or "Show as usual" while any quiet of [personId] is
/// active. Which one is read anew each time the menu is built.
PopupMenuEntry<void> _quietForwardsMenuEntry(
  BuildContext context, {
  required String personId,
}) {
  final l10n = L10n.of(context)!;
  // A failed read is shown by the entry and by its tap.
  final quieted = Future.sync(
    () => GetIt.I<QuietForwardsCase>().isQuieted(senderId: personId),
  )..ignore();
  return PopupMenuItem<void>(
    onTap: () => unawaited(
      _toggleQuietForwards(context, personId: personId, quieted: quieted),
    ),
    child: FutureBuilder<bool>(
      future: quieted,
      builder: (context, snapshot) => TenturaMenuItemLabel(
        icon: snapshot.data ?? false
            ? Icons.notifications_active_outlined
            : Icons.notifications_off_outlined,
        label: switch (snapshot.data) {
          true => l10n.peopleShowAsUsual,
          false => l10n.peopleQuietForwards,
          null => snapshot.hasError ? l10n.errorGenericAction : '',
        },
      ),
    ),
  );
}

/// Does what the entry offered: ends the quiet if [quieted], else starts one.
Future<void> _toggleQuietForwards(
  BuildContext context, {
  required String personId,
  required Future<bool> quieted,
}) async {
  final l10n = L10n.of(context)!;
  final messenger = resolveSnackBarMessenger(context);
  try {
    final quietCase = GetIt.I<QuietForwardsCase>();
    if (await quieted) {
      await quietCase.showAsUsual(senderId: personId);
    } else {
      await quietCase.quietSender(senderId: personId);
    }
  } on Object {
    showSnackBarOn(messenger, text: l10n.errorGenericAction, isError: true);
  }
}

/// The person menu's entries: [leading] ones (e.g. "Profile"), then
/// "Add to tag…" and the quiet-forwards entry for [personId] unless [canTag]
/// is false (the viewer's own row, or tags are off).
List<PopupMenuEntry<void>> personMenuEntries(
  BuildContext context, {
  required String personId,
  bool canTag = true,
  List<PopupMenuEntry<void>> leading = const [],
  List<PopupMenuEntry<void>> trailing = const [],
}) => [
  ...leading,
  if (canTag) ...[
    addToTagMenuEntry(context, personId: personId),
    _quietForwardsMenuEntry(context, personId: personId),
  ],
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
