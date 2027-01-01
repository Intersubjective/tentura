import 'package:flutter/material.dart';

import '../../ui/l10n/l10n.dart';
import '../tentura_spacing.dart';
import '../tentura_tokens.dart';
import 'tentura_count_badge.dart';
import 'tentura_edge_faded_row.dart';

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
    String fadeKeyPrefix = 'filter_chip_row',
    required List<TenturaFilterChipItem<T>> items,
    required T selected,
    required ValueChanged<T> onSelected,
    ({String label, VoidCallback onRemove})? extraScope,
    Key Function(T)? itemKey,
    bool showCheckmark = false,
    bool compact = false,
  }) {
    if (_lastSelection != selected || _selectedKey.currentContext == null) {
      _lastSelection = selected;
      _revealSelection();
    }
    final tt = context.tt;
    final gap = tt.tightGap;
    Widget buildChip(TenturaFilterChipItem<T> item) {
      final isSelected = extraScope == null && selected == item.value;
      final chip = FilterChip(
        key: isSelected ? _selectedKey : null,
        selected: isSelected,
        showCheckmark: showCheckmark,
        padding: compact
            ? EdgeInsetsDirectional.symmetric(
                horizontal: tt.iconTextGap,
                vertical: TenturaSpacing.photoGap,
              )
            : null,
        // Selected chips keep the outline so the row reads as one group
        // (#1654). Compact chips paint it outside: an inside outline adds to
        // RawChip's 32 px minimum. Full-size rows have no padding, so an
        // outside outline would be clipped at the row edge.
        side: BorderSide(
          color: Theme.of(context).colorScheme.outline,
          strokeAlign: compact
              ? BorderSide.strokeAlignOutside
              : BorderSide.strokeAlignInside,
        ),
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
      );
      return itemKey == null
          ? chip
          : KeyedSubtree(key: itemKey(item.value), child: chip);
    }

    final surface = Theme.of(context).colorScheme.surface;
    return TenturaEdgeFadedRow(
      fadeKeyPrefix: fadeKeyPrefix,
      // Match nested scaffolds that paint [ColorScheme.surface], not only the
      // root scaffold background (#1712 chip-row scroll cue).
      color: surface,
      child: SingleChildScrollView(
        key: scrollKey,
        scrollDirection: Axis.horizontal,
        padding: compact
            ? EdgeInsetsDirectional.symmetric(horizontal: gap)
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            for (final item in items) buildChip(item),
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
      ),
    );
  }
}
