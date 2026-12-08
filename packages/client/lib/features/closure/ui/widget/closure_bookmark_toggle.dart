import 'package:flutter/material.dart';

import 'package:tentura/ui/l10n/l10n.dart';

/// Adds a localized toggle state to Material's [IconButton] for closure marks.
/// `SupportToggle` is a separate text action that records peer support.
class ClosureBookmarkToggle extends StatelessWidget {
  const ClosureBookmarkToggle({
    required this.name,
    required this.marked,
    required this.onChanged,
    this.showTooltip = false,
    super.key,
  });

  final String name;
  final bool marked;
  final ValueChanged<bool> onChanged;
  final bool showTooltip;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final label = l10n.closureAuthorBookmarkLabel(name);
    void toggle() => onChanged(!marked);

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      toggled: marked,
      label: label,
      onTap: toggle,
      child: IconButton(
        tooltip: showTooltip ? label : null,
        onPressed: toggle,
        icon: Icon(marked ? Icons.bookmark : Icons.bookmark_border),
      ),
    );
  }
}
