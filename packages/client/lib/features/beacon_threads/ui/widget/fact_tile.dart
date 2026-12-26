import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import 'room_attachment_widgets.dart';

typedef FactTileAction = ({String label, VoidCallback onPressed});

/// One fact in a list of facts (the picker's scopes, «My facts»): thumbnail
/// or fact icon, ★ when [saved], the ⋮ [menu], or «No longer available» with
/// removal only when there is no [text].
class FactTile extends StatelessWidget {
  const FactTile({
    required this.text,
    this.attachments = const [],
    this.origin,
    this.saved = false,
    this.onTap,
    this.menu = const [],
    this.unavailableRemove,
    super.key,
  });

  /// Null when the viewer can no longer read the fact.
  final String? text;
  final List<RoomMessageAttachment> attachments;

  /// Where the fact lives, shown under the text of a readable fact.
  final String? origin;
  final bool saved;
  final VoidCallback? onTap;

  /// Actions of a readable fact.
  final List<FactTileAction> menu;

  /// The only action of an unavailable fact.
  final FactTileAction? unavailableRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final text = this.text;
    final origin = this.origin;
    if (text == null) {
      final remove = unavailableRemove;
      return ListTile(
        leading: Icon(Icons.fact_check_outlined, size: tt.iconSize),
        title: Text(
          l10n.beaconRoomFactPickerSavedUnavailable,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TenturaText.bodyMedium(tt.textMuted),
        ),
        // An unavailable row offers only removal (plan §6.3).
        trailing: remove == null
            ? null
            : IconButton(
                tooltip: remove.label,
                icon: Icon(Icons.close, size: tt.iconSize),
                onPressed: remove.onPressed,
              ),
      );
    }
    final images = attachments
        .where((a) => a.isImage && a.imageId.isNotEmpty)
        .toList();
    return ListTile(
      leading: images.isNotEmpty
          ? roomAttachmentPhoto(images.first, size: tt.avatarSize)
          : Icon(Icons.fact_check_outlined, size: tt.iconSize),
      title: Text(
        text.trim().isEmpty && images.isNotEmpty
            ? l10n.beaconRoomPinFactAttachmentBodyFallback
            : text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: origin == null
          ? null
          : Text(origin, style: TenturaText.bodySmall(tt.textMuted)),
      trailing: saved || menu.isNotEmpty
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (saved)
                  Icon(
                    Icons.star,
                    size: tt.iconSize,
                    semanticLabel: l10n.beaconRoomFactPickerTabSaved,
                  ),
                if (menu.isNotEmpty)
                  Builder(
                    builder: (anchor) => IconButton(
                      icon: const Icon(Icons.more_vert),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).showMenuTooltip,
                      onPressed: () => unawaited(
                        showAnchoredPopupMenu<void>(
                          anchorContext: anchor,
                          sheetTitle: l10n.beaconHudOverflowMore,
                          items: [
                            for (final action in menu)
                              PopupMenuItem<void>(
                                onTap: action.onPressed,
                                child: Text(action.label),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            )
          : null,
      onTap: onTap,
    );
  }
}
