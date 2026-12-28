import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

/// Owner CTA row stacks vertically below this width (`BeaconOperationalHeaderCard` chips).
const double kCardTriageActionRowNarrowMaxWidth = 380;
const double _kCardTriageActionRowIconOnlyMaxWidth = 96;

/// Triage actions for beacon cards with Offer Help, Forward, and a trailing action.
class CardTriageActionRow extends StatelessWidget {
  const CardTriageActionRow({
    this.onForward,
    this.onOfferHelp,
    this.secondaryLabel,
    this.secondaryIcon,
    this.secondaryTooltip,
    this.onSecondary,
    super.key,
  });

  final Future<void> Function()? onOfferHelp;
  final VoidCallback? onForward;
  final String? secondaryLabel;
  final IconData? secondaryIcon;

  /// Shown for the icon-only trailing action (a11y / long-press hint).
  final String? secondaryTooltip;

  final Future<void> Function()? onSecondary;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tt = context.tt;
    final actionLabelStyle = theme.textTheme.labelLarge!;
    final hasOfferHelp = onOfferHelp != null;
    final hasForward = onForward != null;
    final hasSecondary =
        onSecondary != null &&
        (secondaryLabel != null || secondaryIcon != null);

    // #723: each button is one node carrying its name, tap and identifier.
    final forwardBtn = hasForward
        ? OneNodeButton(
            identifier: TestIds.inboxForward,
            enabled: true,
            label: l10n.labelForward,
            hint: l10n.forwardActionTooltip,
            onTap: onForward,
            child: Tooltip(
              message: l10n.forwardActionTooltip,
              child: OutlinedButton.icon(
                key: TestIds.key(TestIds.inboxForward),
                onPressed: onForward,
                icon: Icon(Icons.send, size: 18, color: tt.info),
                label: Text(
                  l10n.labelForward,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: tt.info,
                  textStyle: actionLabelStyle.copyWith(color: tt.info),
                  // No compact density: it would shrink the 48dp target.
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  alignment: Alignment.center,
                ),
              ),
            ),
          )
        : null;

    Future<void> offerHelp() async {
      await onOfferHelp?.call();
    }

    final offerHelpBtn = OneNodeButton(
      identifier: TestIds.inboxOfferHelp,
      enabled: hasOfferHelp,
      label: l10n.labelOfferHelp,
      onTap: offerHelp,
      child: FilledButton.icon(
        key: TestIds.key(TestIds.inboxOfferHelp),
        onPressed: offerHelp,
        icon: const Icon(Icons.volunteer_activism_outlined, size: 20),
        label: Text(
          l10n.labelOfferHelp,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
        ),
        style: FilledButton.styleFrom(
          textStyle: actionLabelStyle.copyWith(color: scheme.onPrimary),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          alignment: Alignment.center,
        ),
      ),
    );

    final trailingActionStyle = TextButton.styleFrom(
      foregroundColor: scheme.onSurfaceVariant,
      textStyle: actionLabelStyle.copyWith(color: scheme.onSurfaceVariant),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    );

    Widget? trailingAction;
    if (hasSecondary) {
      Future<void> onTap() async {
        await onSecondary?.call();
      }

      if (secondaryIcon != null && secondaryLabel != null) {
        trailingAction = TextButton.icon(
          style: trailingActionStyle,
          onPressed: () async {
            await onTap();
          },
          icon: Icon(secondaryIcon, size: 16),
          label: Text(
            secondaryLabel!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      } else if (secondaryIcon != null) {
        final tip = secondaryTooltip?.trim();
        trailingAction = OneNodeButton(
          identifier: TestIds.inboxDismiss,
          enabled: true,
          // Never an unnamed button, even without a tooltip.
          label: tip == null || tip.isEmpty ? l10n.buttonDismiss : tip,
          onTap: onTap,
          child: IconButton(
            key: TestIds.key(TestIds.inboxDismiss),
            onPressed: () async {
              await onTap();
            },
            icon: Icon(secondaryIcon, size: 22),
            style: IconButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
              // No compact density: it would shrink the 48dp minimum to 40.
              padding: const EdgeInsets.all(8),
              minimumSize: const Size.square(kMinInteractiveDimension),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            tooltip: tip != null && tip.isNotEmpty ? tip : null,
          ),
        );
      } else {
        trailingAction = TextButton(
          style: trailingActionStyle,
          onPressed: () async {
            await onTap();
          },
          child: Text(
            secondaryLabel!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      }
    }

    Widget compactLayout() {
      final trailingButton = trailingAction;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasOfferHelp) ...[
            offerHelpBtn,
            if (hasForward || hasSecondary) SizedBox(height: tt.tightGap),
          ],
          if (hasForward &&
              trailingButton != null &&
              secondaryIcon != null &&
              secondaryLabel == null)
            Row(
              children: [
                Expanded(child: forwardBtn!),
                SizedBox(width: tt.rowGap),
                trailingButton,
              ],
            )
          else ...[
            if (hasForward) forwardBtn!,
            if (trailingButton != null) ...[
              if (hasForward) SizedBox(height: tt.tightGap),
              Align(
                alignment: Alignment.centerLeft,
                child: trailingButton,
              ),
            ],
          ],
        ],
      );
    }

    Widget wideLayout() {
      return Row(
        children: [
          if (hasOfferHelp) ...[
            offerHelpBtn,
            if (hasForward) ...[
              const SizedBox(width: kSpacingSmall),
              forwardBtn!,
            ],
          ] else if (hasForward)
            forwardBtn!,
          if (hasSecondary && trailingAction != null) ...[
            const SizedBox(width: kSpacingSmall),
            trailingAction,
          ],
        ],
      );
    }

    Widget iconButton({
      required IconData icon,
      required String tooltip,
      required Color color,
      required VoidCallback onPressed,
    }) {
      return Align(
        alignment: Alignment.centerLeft,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          tooltip: tooltip,
          style: IconButton.styleFrom(
            foregroundColor: color,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      );
    }

    Widget iconOnlyLayout() {
      final tip = secondaryTooltip?.trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasOfferHelp) ...[
            iconButton(
              icon: Icons.volunteer_activism_outlined,
              tooltip: l10n.labelOfferHelp,
              color: scheme.primary,
              onPressed: () async {
                await onOfferHelp?.call();
              },
            ),
            if (hasForward) SizedBox(height: tt.tightGap),
          ],
          if (hasForward)
            iconButton(
              icon: Icons.send,
              tooltip: l10n.forwardActionTooltip,
              color: tt.info,
              onPressed: onForward!,
            ),
          if (hasSecondary && trailingAction != null) ...[
            SizedBox(height: tt.tightGap),
            iconButton(
              icon: secondaryIcon ?? Icons.more_horiz,
              tooltip: tip != null && tip.isNotEmpty
                  ? tip
                  : secondaryLabel ?? '',
              color: scheme.onSurfaceVariant,
              onPressed: () async {
                await onSecondary?.call();
              },
            ),
          ],
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (maxWidth.isFinite &&
            maxWidth < _kCardTriageActionRowIconOnlyMaxWidth) {
          return iconOnlyLayout();
        }

        final useWide =
            context.windowClass != WindowClass.compact &&
            (!maxWidth.isFinite ||
                maxWidth > kCardTriageActionRowNarrowMaxWidth);

        return useWide ? wideLayout() : compactLayout();
      },
    );
  }
}
