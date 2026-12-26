import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Short explanation behind an ⓘ / 🔒 tap on the profile, so the profile
/// itself stays one compact line per fact (#134, #140). [lineIcons] lead the
/// matching [lines] when set.
Future<void> showProfileInfoSheet(
  BuildContext context, {
  required String title,
  required List<String> lines,
  List<IconData?> lineIcons = const [],
}) => showTenturaAdaptiveSheet<void>(
  context: context,
  useRootNavigator: true,
  builder: (ctx) {
    final theme = Theme.of(ctx);
    final tt = ctx.tt;
    return TenturaSheetBody(
      header: TenturaSheetHeader(title: title),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, line) in lines.indexed) ...[
            if (i > 0) SizedBox(height: tt.rowGap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (lineIcons.elementAtOrNull(i) case final icon?) ...[
                  Icon(
                    icon,
                    size: tt.iconSize,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  SizedBox(width: tt.iconTextGap),
                ],
                Expanded(
                  child: Text(line, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  },
);

/// One compact profile fact: a leading icon (tappable when [onIconTap] is
/// set), wrapping text, and an optional trailing action.
class ProfileFactRow extends StatelessWidget {
  const ProfileFactRow({
    required this.icon,
    required this.text,
    this.iconTooltip,
    this.onIconTap,
    this.onTextTap,
    this.richText,
    this.trailing,
    this.compactLeading = false,
    super.key,
  });

  final IconData icon;
  final String text;
  final String? iconTooltip;
  final VoidCallback? onIconTap;
  final VoidCallback? onTextTap;
  final Widget? trailing;
  final bool compactLeading;

  /// Replaces [text] visually (inline icons); [text] stays the semantics
  /// fallback.
  final InlineSpan? richText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tt = context.tt;
    final color = compactLeading
        ? tt.textMuted
        : theme.colorScheme.onSurfaceVariant;
    final iconWidget = Icon(
      icon,
      size: tt.iconSize,
      color: compactLeading ? tt.icon : color,
    );
    final label = Text.rich(
      richText ?? TextSpan(text: text),
      semanticsLabel: richText == null ? null : text,
      style: theme.textTheme.bodySmall?.copyWith(color: color),
    );
    return Row(
      children: [
        if (onIconTap == null)
          if (compactLeading)
            Padding(
              padding: EdgeInsetsDirectional.only(end: tt.tightGap * 2),
              child: iconWidget,
            )
          else
            SizedBox.square(
              dimension: kMinInteractiveDimension,
              child: Center(child: iconWidget),
            )
        else
          IconButton(
            onPressed: onIconTap,
            tooltip: iconTooltip,
            icon: iconWidget,
          ),
        Expanded(
          child: onTextTap == null
              ? label
              : InkWell(
                  onTap: onTextTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: label,
                    ),
                  ),
                ),
        ),
        ?trailing,
      ],
    );
  }
}
