import 'package:flutter/material.dart';

import '../../ui/l10n/l10n.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';

typedef TenturaFilterChipItem<T> = ({
  T value,
  String label,
  int count,
});

/// Composes the design-system filter row from Material chips and a horizontal
/// scroll view. Keep one instance in the owning screen's state so changing
/// the selected filter reveals it without resetting manual scrolling on rebuild.
class TenturaFilterChipRow<T extends Object> {
  static const scrollKey = ValueKey('tentura-filter-chip-row');

  final _selectedKey = GlobalKey();
  T? _lastSelection;

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final context = _selectedKey.currentContext;
      if (context == null || !context.mounted) return;
      final target = context.findRenderObject();
      if (target == null) return;
      final position = Scrollable.of(context, axis: Axis.horizontal).position;
      // Reveal either clipped edge without moving the vertical page scroll.
      await position.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      if (!context.mounted) return;
      await position.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  Widget build(
    BuildContext context, {
    required List<TenturaFilterChipItem<T>> items,
    required T selected,
    required ValueChanged<T> onSelected,
    ({String label, VoidCallback onRemove})? extraScope,
  }) {
    if (_lastSelection != selected || _selectedKey.currentContext == null) {
      _lastSelection = selected;
      _revealSelection();
    }
    final gap = context.tt.tightGap;
    return SingleChildScrollView(
      key: scrollKey,
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: gap,
        children: [
          for (final item in items)
            FilterChip(
              key: extraScope == null && selected == item.value
                  ? _selectedKey
                  : null,
              selected: extraScope == null && selected == item.value,
              showCheckmark: false,
              onSelected: (_) => onSelected(item.value),
              label: item.count <= 0
                  ? Text(item.label)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: gap,
                      children: [
                        Text(item.label),
                        TenturaCountBadge.neutral(count: item.count),
                      ],
                    ),
            ),
          if (extraScope != null)
            InputChip(
              key: _selectedKey,
              label: Text(extraScope.label),
              selected: true,
              showCheckmark: false,
              onDeleted: extraScope.onRemove,
              deleteButtonTooltipMessage: L10n.of(context)?.buttonRemove,
            ),
        ],
      ),
    );
  }
}
