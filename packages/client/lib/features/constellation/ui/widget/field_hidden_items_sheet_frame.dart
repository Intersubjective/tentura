import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The Field's hidden-list body and header inside [showTenturaAdaptiveSheet].
/// The adaptive sheet owns the route, not the list states or its height cap.
class FieldHiddenItemsSheetFrame extends StatelessWidget {
  const FieldHiddenItemsSheetFrame({
    required this.title,
    required this.emptyTitle,
    required this.loading,
    required this.hasError,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
    this.loadingMore = false,
    this.fillHeight = false,
    super.key,
  });

  final String title;
  final String emptyTitle;
  final bool loading;
  final bool hasError;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;
  final bool loadingMore;

  /// Personal hides fill the sheet and use the tighter header gap. Shared
  /// entries retain the looser header spacing and flexible body.
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final media = MediaQuery.of(context);
    const progress = Center(child: TenturaCircularProgress());
    final body = switch ((loading, hasError, itemCount)) {
      (true, _, _) => progress,
      (_, true, _) => TenturaEmptyState(
        icon: Icons.error_outline,
        title: L10n.of(context)!.errorGenericAction,
      ),
      (_, _, 0) => TenturaEmptyState(
        icon: Icons.visibility_off_outlined,
        title: emptyTitle,
      ),
      _ => ListView.separated(
        controller: controller,
        padding: EdgeInsets.fromLTRB(
          tt.screenHPadding,
          tt.tightGap,
          tt.screenHPadding,
          media.padding.bottom + tt.rowGap,
        ),
        itemCount: itemCount + (loadingMore ? 1 : 0),
        separatorBuilder: (_, _) => SizedBox(height: tt.tightGap),
        itemBuilder: (context, index) =>
            index == itemCount ? progress : itemBuilder(context, index),
      ),
    };
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
      child: Column(
        mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: tt.screenHPadding),
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          SizedBox(height: fillHeight ? tt.tightGap : tt.rowGap),
          Flexible(
            fit: fillHeight ? FlexFit.tight : FlexFit.loose,
            child: body,
          ),
        ],
      ),
    );
  }
}

/// A hidden Field entry with its original top-aligned card and Show target.
/// [TenturaListRow] adds its own insets and constrains the trailing slot, which
/// would move these existing actions on narrow screens.
class HiddenItemRow extends StatelessWidget {
  const HiddenItemRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onShow,
    this.hiddenOn,
    this.actionKey,
    this.stackAction = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? hiddenOn;
  final String actionLabel;
  final VoidCallback? onShow;
  final Key? actionKey;
  final bool stackAction;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final hiddenOn = this.hiddenOn;
    final action = FilledButton.tonal(
      key: actionKey,
      onPressed: onShow,
      child: Text(actionLabel),
    );
    return Card(
      child: Padding(
        padding: tt.cardPadding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: tt.iconSize, color: tt.textMuted),
            SizedBox(width: tt.avatarTextGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: TenturaText.bodyMedium(tt.text)),
                  if (hiddenOn != null) SizedBox(height: tt.tightGap / 2),
                  Text(subtitle, style: TenturaText.bodySmall(tt.textMuted)),
                  if (hiddenOn != null) ...[
                    SizedBox(height: tt.tightGap / 2),
                    Text(hiddenOn, style: TenturaText.bodySmall(tt.textFaint)),
                  ],
                  if (stackAction)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: action,
                    ),
                ],
              ),
            ),
            if (hiddenOn != null) SizedBox(width: tt.tightGap),
            if (!stackAction) action,
          ],
        ),
      ),
    );
  }
}
