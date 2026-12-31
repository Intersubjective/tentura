import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

/// The footer of the picker: how many are picked, Clear and Forward. The notes
/// are in the `ForwardSendForm` it opens.
class ForwardBottomComposer extends StatelessWidget {
  const ForwardBottomComposer({
    required this.selectedIds,
    required this.onForward,
    this.onClear,
    this.sendLabel,
    this.opensSendForm = false,
    super.key,
  });

  final Set<String> selectedIds;
  final VoidCallback? onForward;

  /// Clears the selection; null hides the button.
  final VoidCallback? onClear;

  /// Label of the send button for `count` recipients; defaults to
  /// «Forward ({count})». It stays on the disabled button too («Send to 0»,
  /// #441, #720): the hint to pick someone is a line above it.
  final String Function(int count)? sendLabel;

  /// The button leads to the send form: no «send» icon, as nothing is sent yet.
  final bool opensSendForm;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context)!;
    final enabled = onForward != null;
    final label = (sendLabel ?? l10n.forwardToCount)(selectedIds.length);
    final compactVertical = context.shortViewportHeight;
    final edgePadding = compactVertical ? tt.tightGap : tt.rowGap;
    // On a wide window the buttons keep their own width, at the end.
    final fills = context.windowClass == WindowClass.compact;
    // Two buttons side by side do not fit large text, and on a phone already
    // moderately large text breaks the main label.
    final stacks =
        MediaQuery.textScalerOf(context).scale(1) > (fills ? 1.15 : 1.3);
    final ink = enabled ? scheme.primary : tt.textMuted;

    // Notice bars float above this composer instead of covering «Forward to
    // N» (#406).
    return SnackBarClearance(
      child: DecoratedBox(
        // Marks where the scrolling list ends, so a cut-off row does not look
        // like it slides under the footer (#441).
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tt.border)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tt.screenHPadding,
              edgePadding,
              tt.screenHPadding,
              edgePadding,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Nobody picked: say what is missing beside the disabled
                // button instead of on it (#720).
                if (selectedIds.isEmpty && !compactVertical) ...[
                  Text(
                    l10n.selectRecipients,
                    textAlign: fills ? TextAlign.center : TextAlign.end,
                    style: TenturaText.bodySmall(tt.textMuted),
                  ),
                  SizedBox(height: tt.rowGap / 2),
                ],
                Flex(
                  direction: stacks ? Axis.vertical : Axis.horizontal,
                  mainAxisAlignment: MainAxisAlignment.end,
                  crossAxisAlignment: !stacks
                      ? CrossAxisAlignment.center
                      : fills
                      ? CrossAxisAlignment.stretch
                      : CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onClear case final clear?) ...[
                      Semantics(
                        identifier: TestIds.forwardClearSelection,
                        child: TextButton(
                          key: TestIds.key(TestIds.forwardClearSelection),
                          onPressed: clear,
                          child: Text(l10n.forwardClearSelection),
                        ),
                      ),
                      SizedBox(width: tt.rowGap),
                    ],
                    Flexible(
                      flex: stacks ? 0 : 1,
                      fit: stacks || !fills ? FlexFit.loose : FlexFit.tight,
                      // The identifier sits on the button's own node: a wrapper
                      // that also said `button` showed a second «Send» button
                      // around the real one (#723), as in help_offer_tile.dart.
                      // It also reports focus when Tab lands on it (#415), and a
                      // screen reader hears why it is disabled (#720).
                      child: OneNodeButton(
                        identifier: TestIds.forwardSubmit,
                        enabled: enabled,
                        label: label,
                        hint: enabled ? null : l10n.selectRecipients,
                        onTap: onForward,
                        child: OutlinedButton(
                          key: TestIds.key(TestIds.forwardSubmit),
                          onPressed: onForward,
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size(0, tt.buttonHeight),
                            padding: EdgeInsets.symmetric(
                              horizontal: tt.cardPadding.top,
                            ),
                            // With nobody chosen it stays a button, disabled: a
                            // muted outline, so it neither reads as a section
                            // label nor as the live action (#441).
                            side: BorderSide(
                              color: enabled ? scheme.primary : tt.border,
                            ),
                            disabledForegroundColor: tt.textMuted,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!opensSendForm) ...[
                                Icon(Icons.send, size: tt.iconSize, color: ink),
                                SizedBox(width: tt.rowGap),
                              ],
                              Flexible(
                                child: Text(
                                  label,
                                  style: TenturaText.command(ink),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
