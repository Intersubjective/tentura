import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'people_tag_filter_options.dart';

/// «Tags» button with a checklist: narrows a list of people by one or more
/// tags on a phone, where the chips of `ForwardTagPicker` take too much
/// height. `showAnchoredPopupMenu` closes on the first pick, so the checklist
/// is a [TenturaMenuAnchor], which Back closes before the screen.
class PeopleTagFilterMenu extends StatelessWidget {
  const PeopleTagFilterMenu({
    required this.options,
    required this.activeIds,
    required this.onToggle,
    required this.onClear,
    super.key,
  });

  static const buttonKey = Key('PeopleTagFilterMenu.button');
  static const doneKey = Key('PeopleTagFilterMenu.done');
  static const clearKey = Key('PeopleTagFilterMenu.clear');

  static Key itemKey(String tagId) =>
      ValueKey('PeopleTagFilterMenu.item.$tagId');

  final List<PeopleTagFilterOption> options;
  final Set<String> activeIds;
  final ValueChanged<PeopleTagFilterOption> onToggle;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final active = options.where((o) => activeIds.contains(o.id)).length;
    // Half the screen leaves room for the checkbox and the count.
    final nameWidth = MediaQuery.sizeOf(context).width / 2;

    return TenturaMenuAnchor(
      menuChildren: [
        for (final option in options)
          CheckboxMenuButton(
            key: itemKey(option.id),
            value: activeIds.contains(option.id),
            closeOnActivate: false,
            onChanged: (_) => onToggle(option),
            trailingIcon: Text(
              '${option.count}',
              style: TenturaText.bodySmall(tt.textMuted),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: nameWidth),
              // The item reads as «name, count»; the chip hugs its name.
              child: Semantics(
                label: option.name,
                excludeSemantics: true,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  child: PeopleTagFilterChip(
                    option: option,
                    maxWidth: nameWidth,
                  ),
                ),
              ),
            ),
          ),
        const TenturaHairlineDivider(),
        Builder(
          builder: (menuContext) => Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.tightGap),
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  key: clearKey,
                  onPressed: active == 0 ? null : onClear,
                  child: Text(l10n.peopleTagsFilterReset),
                ),
                TextButton(
                  key: doneKey,
                  onPressed: () => MenuController.maybeOf(menuContext)?.close(),
                  child: Text(l10n.peopleTagsFilterDone),
                ),
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller, _) {
        void toggleMenu() =>
            controller.isOpen ? controller.close() : controller.open();
        const icon = Icon(Icons.expand_more);
        final label = Text(
          active == 0
              ? l10n.peopleTagsFilterButton
              : l10n.peopleTagsFilterButtonActive(active),
        );
        return active == 0
            ? OutlinedButton.icon(
                key: buttonKey,
                iconAlignment: IconAlignment.end,
                onPressed: toggleMenu,
                icon: icon,
                label: label,
              )
            : FilledButton.icon(
                key: buttonKey,
                iconAlignment: IconAlignment.end,
                onPressed: toggleMenu,
                icon: icon,
                label: label,
              );
      },
    );
  }
}
