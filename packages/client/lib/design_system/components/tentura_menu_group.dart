import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_section_header.dart';
import 'tentura_status_text.dart';

/// Horizontal geometry shared by [TenturaMenuGroup] and [TenturaMenuTile], so
/// the section header, the leading icons, the titles and the dividers sit on
/// the same two keylines.
extension TenturaMenuKeylines on TenturaTokens {
  /// Start of the leading icon inside the group surface.
  double get menuIconStart => cardPadding.left;

  /// Start of the title / subtitle text inside the group surface.
  double get menuTextStart => menuIconStart + iconSize + avatarTextGap;
}

/// A titled group of navigation rows on one bordered surface.
///
/// The settings and profile screens used stacks of full-width outlined
/// buttons for navigation: no chevron to say "this opens a page", 32–40 dp
/// rows, and destructive commands indistinguishable from help links. This is
/// the list form Material 3 uses for the same job.
class TenturaMenuGroup extends StatefulWidget {
  const TenturaMenuGroup({
    required this.children,
    this.title,
    this.leadingIcons = true,
    super.key,
  });

  /// Titled section, including its leading section gap. Do not wrap in an
  /// additional spacer. Untitled surfaces use the unnamed constructor.
  const TenturaMenuGroup.section({
    required String title,
    required this.children,
    this.leadingIcons = true,
    super.key,
  }) : title = title;

  /// Section label, rendered by [TenturaSectionHeader] on the icon keyline.
  final String? title;

  /// Usually [TenturaMenuTile]s. Hidden (zero-size) children get no divider.
  final List<Widget> children;

  /// Whether the rows start with an icon. Without one their titles sit on the
  /// icon keyline, and the dividers follow them.
  final bool leadingIcons;

  @override
  State<TenturaMenuGroup> createState() => _TenturaMenuGroupState();
}

class _TenturaMenuGroupState extends State<TenturaMenuGroup> {
  final _columnKey = GlobalKey();
  var _dividersBefore = <int>{};
  var _measurementScheduled = false;

  void _scheduleMeasurement() {
    if (_measurementScheduled) return;
    _measurementScheduled = true;
    // Row visibility is only known after layout. Rebuild only if the set
    // of separator positions changes, and never during layout itself.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measurementScheduled = false;
      if (!mounted) return;
      final column = _columnKey.currentContext?.findRenderObject();
      if (column is! RenderFlex || !column.hasSize) return;

      final dividersBefore = <int>{};
      var hasVisibleRow = false;
      var index = 0;
      // Each row has a stable separator slot immediately before it.
      var slot = column.firstChild;
      while (slot != null) {
        final row = column.childAfter(slot);
        if (row == null) break;
        if (row.size.height > 0) {
          if (hasVisibleRow) dividersBefore.add(index);
          hasVisibleRow = true;
        }
        index++;
        slot = column.childAfter(row);
      }
      if (!setEquals(_dividersBefore, dividersBefore)) {
        setState(() => _dividersBefore = dividersBefore);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final title = widget.title;
    // SizeChangedLayoutNotifier doesn't report a row's first layout.
    _scheduleMeasurement();
    final rows = <Widget>[];
    for (final (index, child) in widget.children.indexed) {
      rows.addAll([
        // Keep the slot's widget type stable so toggling dividers doesn't
        // replace unkeyed rows (and their state).
        SizedBox(
          child: _dividersBefore.contains(index)
              ? Divider(
                  indent: widget.leadingIcons
                      ? tt.menuTextStart
                      : tt.menuIconStart,
                  height: 1,
                )
              : null,
        ),
        SizeChangedLayoutNotifier(
          key: child.key == null ? null : ValueKey(child.key),
          child: child,
        ),
      ]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          TenturaSectionHeader(
            label: title,
            spacing: SectionSpacing.separated,
          ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _scheduleMeasurement();
              return false;
            },
            child: Column(
              key: _columnKey,
              mainAxisSize: MainAxisSize.min,
              children: rows,
            ),
          ),
        ),
      ],
    );
  }
}

/// One navigation or command row inside a [TenturaMenuGroup].
class TenturaMenuTile extends StatelessWidget {
  const TenturaMenuTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.subtitleTone = TenturaTone.neutral,
    this.detail,
    this.semanticsLabel,
    this.onTap,
    this.trailing,
    this.keepChevron = false,
    this.canRequestFocus = true,
    this.destructive = false,
    this.opensPage = true,
    this.enabled,
    super.key,
  });

  final IconData icon;
  final String title;

  /// Supporting line; wraps, never ellipsised.
  final String? subtitle;

  final TenturaTone subtitleTone;

  /// Optional additional supporting line.
  final String? detail;

  /// A single spoken label for a row without separate trailing actions.
  final String? semanticsLabel;

  final VoidCallback? onTap;

  /// Replaces the default chevron unless [keepChevron] is set.
  final Widget? trailing;

  final bool keepChevron;

  /// Whether the row action can receive keyboard focus.
  final bool canRequestFocus;

  /// Error-coloured icon and title, and no chevron: it acts, it does not
  /// navigate.
  final bool destructive;

  /// Whether the row shows a chevron (it opens another page or sheet).
  final bool opensPage;

  /// Defaults to "has [onTap]". Pass `true` for a display row whose action
  /// lives in [trailing], so it is not drawn as disabled.
  final bool? enabled;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final enabled = this.enabled ?? onTap != null;
    final base = destructive ? tt.danger : tt.text;
    final fg = enabled ? base : base.withValues(alpha: 0.38);
    final action = enabled ? onTap : null;
    final subtitle = this.subtitle;
    final detail = this.detail;
    final supportingStyle = TenturaText.bodySmall(
      tenturaToneColor(tt, subtitleTone),
    );
    final trailing = this.trailing;
    final chevron = opensPage && !destructive
        ? Icon(Icons.chevron_right, color: tt.textFaint)
        : null;
    final tile = ListTile(
      onTap: canRequestFocus ? action : null,
      mouseCursor: canRequestFocus ? null : MouseCursor.defer,
      enabled: enabled,
      minTileHeight: math.max(
        tt.buttonHeight,
        kMinInteractiveDimension + tt.rowGap,
      ),
      contentPadding: EdgeInsets.only(
        left: tt.menuIconStart,
        right: tt.rowGap,
      ),
      horizontalTitleGap: tt.avatarTextGap,
      minLeadingWidth: tt.iconSize,
      // Desktop density trims the title gap by 4 dp; the dividers and notes
      // are drawn on [menuTextStart], so the gap must be the token itself.
      visualDensity: VisualDensity.standard,
      leading: Icon(
        icon,
        size: tt.iconSize,
        color: destructive ? fg : (enabled ? tt.textMuted : fg),
      ),
      title: Text(title, style: TenturaText.bodyMedium(fg)),
      subtitle: detail == null
          ? (subtitle == null ? null : Text(subtitle, style: supportingStyle))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subtitle != null) Text(subtitle, style: supportingStyle),
                Text(detail, style: supportingStyle),
              ],
            ),
      trailing: keepChevron && trailing != null && chevron != null
          ? Row(mainAxisSize: MainAxisSize.min, children: [trailing, chevron])
          : trailing ?? chevron,
    );
    // ListTile ties its action's focusability to its enabled state. Keep
    // pointer-only picker actions separate from independently focusable controls.
    final row = canRequestFocus || action == null
        ? tile
        : InkWell(onTap: action, canRequestFocus: false, child: tile);
    final label = semanticsLabel;
    return label == null
        ? row
        : Semantics(
            container: true,
            excludeSemantics: true,
            label: label,
            button: action != null,
            onTap: action,
            child: row,
          );
  }
}

/// The switch of a [TenturaMenuTile] whose value may still be loading: until
/// [value] is known the row keeps the room for it and shows no guess.
class TenturaMenuSwitch extends StatelessWidget {
  const TenturaMenuSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Visibility(
    visible: value != null,
    maintainSize: true,
    maintainAnimation: true,
    maintainState: true,
    child: Switch(
      value: value ?? false,
      onChanged: value == null ? null : onChanged,
    ),
  );
}
