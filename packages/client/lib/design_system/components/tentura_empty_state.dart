import 'package:flutter/material.dart';

import '../tentura_spacing.dart';
import '../tentura_text.dart';
import '../tentura_tokens.dart';
import '../tentura_tone.dart';
import 'tentura_status_text.dart';
import 'tentura_text_action.dart';

/// A surface with nothing on it: what it is, why it is empty, what to do.
///
/// One bare grey line ("Nothing to follow yet.") says the list is empty but
/// not what would ever appear there or how to get something onto it. This
/// widget carries the three parts an empty state owes the reader — a glyph,
/// a title and one explanatory line — plus an optional way out.
///
/// For You's cleared/reward states stay with `ForYouEmptyState` /
/// `CaughtUpPanel`: they follow their own rules about what may be claimed.
class TenturaEmptyState extends StatelessWidget {
  const TenturaEmptyState({
    required this.icon,
    required this.title,
    this.body,
    this.extraContent,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.iconTone = TenturaTone.neutral,
    super.key,
  });

  static const titleKey = Key('tentura-empty-state-title');
  static const bodyKey = Key('tentura-empty-state-body');
  static const actionKey = Key('tentura-empty-state-action');

  final IconData icon;
  final String title;

  /// What would appear here and how it gets here. Never ellipsised.
  final String? body;

  /// Context shown below the explanation, such as a known author.
  final Widget? extraContent;

  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final TenturaTone iconTone;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final primaryLabel = actionLabel;
    final primaryCallback = onAction;
    final primaryIcon = actionIcon;
    final secondaryLabel = secondaryActionLabel;
    final secondaryCallback = onSecondaryAction;
    return Center(
      child: SingleChildScrollView(
        padding: tt.cardPadding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: TenturaSpacing.emptyStateMaxWidth,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  icon,
                  size: tt.iconSize * 2,
                  color: iconTone == TenturaTone.neutral
                      ? tt.textFaint
                      : tenturaToneColor(tt, iconTone),
                ),
              ),
              SizedBox(height: tt.rowGap),
              Text(
                title,
                key: titleKey,
                textAlign: TextAlign.center,
                style: TenturaText.titleSmall(tt.text),
              ),
              if (body != null) ...[
                SizedBox(height: tt.tightGap * 2),
                Text(
                  body!,
                  key: bodyKey,
                  textAlign: TextAlign.center,
                  style: TenturaText.bodySmall(tt.textMuted),
                ),
              ],
              if (extraContent case final Widget content) ...[
                SizedBox(height: tt.rowGap),
                content,
              ],
              if (primaryLabel != null && primaryCallback != null) ...[
                SizedBox(height: tt.sectionGap),
                if (primaryIcon == null)
                  FilledButton.tonal(
                    key: actionKey,
                    onPressed: primaryCallback,
                    child: Text(primaryLabel),
                  )
                else
                  FilledButton.tonalIcon(
                    key: actionKey,
                    onPressed: primaryCallback,
                    icon: Icon(primaryIcon),
                    label: Text(primaryLabel),
                  ),
              ],
              if (secondaryLabel != null && secondaryCallback != null) ...[
                SizedBox(height: tt.rowGap),
                TenturaTextAction(
                  label: secondaryLabel,
                  onPressed: secondaryCallback,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
