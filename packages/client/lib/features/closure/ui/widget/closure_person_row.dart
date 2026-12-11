import 'package:flutter/material.dart';

import 'closure_bookmark_toggle.dart';
import 'support_toggle.dart';

/// A closure person with a bookmark and optional peer-support controls.
/// `TenturaListRow` caps trailing width, which clips the supported label on
/// compact Russian screens. This row gives the controls their natural width.
class ClosurePersonRow extends StatelessWidget {
  const ClosurePersonRow({
    required this.name,
    required this.marked,
    required this.onMark,
    this.indicator,
    this.onSupport,
    this.supported = false,
    this.autofocus = false,
    this.showBookmarkTooltip = false,
    super.key,
  });

  final String name;
  final bool marked;
  final ValueChanged<bool> onMark;
  final String? indicator;
  final ValueChanged<bool>? onSupport;
  final bool supported;
  final bool autofocus;
  final bool showBookmarkTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            name,
            style: theme.textTheme.titleSmall,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (indicator case final marker?)
          Text(
            marker,
            style: theme.textTheme.titleSmall?.copyWith(
              color: supported
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (onSupport case final changeSupport?)
          SupportToggle(
            supported: supported,
            autofocus: autofocus,
            onChanged: changeSupport,
          ),
        ClosureBookmarkToggle(
          name: name,
          marked: marked,
          onChanged: onMark,
          showTooltip: showBookmarkTooltip,
        ),
      ],
    );
  }
}
