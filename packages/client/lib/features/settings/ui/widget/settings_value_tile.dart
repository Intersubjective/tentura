import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

/// Language / theme row: a [TenturaMenuTile] with the current value, whose
/// choices open as a sheet on a phone and as a menu at the value on wide
/// windows.
class SettingsValueTile<T extends Object> extends StatefulWidget {
  const SettingsValueTile({
    required this.icon,
    required this.title,
    required this.choices,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final IconData icon;
  final String title;

  /// Label of every value, in display order.
  final Map<T, String> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  State<SettingsValueTile<T>> createState() => _SettingsValueTileState<T>();
}

class _SettingsValueTileState<T extends Object>
    extends State<SettingsValueTile<T>> {
  final _valueKey = GlobalKey();

  Future<void> _choose() async {
    final chosen = await showAnchoredPopupMenu<T>(
      anchorContext: _valueKey.currentContext!,
      sheetTitle: widget.title,
      items: [
        for (final MapEntry(key: value, value: label) in widget.choices.entries)
          PopupMenuItem<T>(
            value: value,
            child: _Choice(label: label, selected: value == widget.selected),
          ),
      ],
    );
    if (chosen != null && chosen != widget.selected) widget.onSelected(chosen);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => TenturaMenuTile(
      icon: widget.icon,
      title: widget.title,
      // A long value or large text wraps and leaves half the row to the title.
      trailing: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
        child: Text(
          key: _valueKey,
          widget.choices[widget.selected] ?? '',
          textAlign: TextAlign.end,
          style: TenturaText.bodyMedium(context.tt.textMuted),
        ),
      ),
      keepChevron: true,
      onTap: () => unawaited(_choose()),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = context.tt;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TenturaText.bodyMedium(
                selected ? scheme.primary : scheme.onSurface,
              ),
            ),
          ),
          SizedBox(width: tt.iconTextGap),
          SizedBox.square(
            dimension: tt.iconSize,
            child: selected
                ? Icon(Icons.check, size: tt.iconSize, color: scheme.primary)
                : null,
          ),
        ],
      ),
    );
  }
}
