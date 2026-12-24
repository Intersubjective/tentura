import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

typedef _MyWorkNavBadgeView = ({
  int obligationCount,
  bool showObligationBadge,
  bool showUnreadDot,
});

/// My Work tab icon: live-obligation count **and** unread dot.
///
/// R7 — this used to `return` as soon as it had a number to show, so a
/// Request with both indicators lit only one of them on the tab above it.
/// `docs/features/request-attention.md` §6 and design-plan D09 both say the
/// two are independent and appear together; the same rule already holds one
/// level down in `RequestAttentionIndicators`, and a tab that disagreed with
/// the cards under it is the M1 failure in miniature.
///
/// Both are announced, but when the number is shown it is the only badge
/// drawn; the dot takes the same top-end corner as on every other nav tab.
class MyWorkNavbarItem extends StatelessWidget {
  const MyWorkNavbarItem({super.key, this.selected = false});

  static const dotKey = ValueKey('my-work-nav-dot');
  static const countKey = ValueKey('my-work-nav-count');

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return BlocSelector<
      HomeAttentionCubit,
      HomeAttentionState,
      _MyWorkNavBadgeView
    >(
      selector: (state) => (
        obligationCount: state.surfaceMyDeskCount,
        showObligationBadge: state.showRedesignMyWorkObligationBadge,
        showUnreadDot: state.showRedesignMyWorkUnreadDot,
      ),
      builder: (context, view) {
        final count = view.obligationCount;
        Widget badged = Icon(selected ? Icons.work : Icons.work_outline);

        // The count badge already signals attention, so the dot is drawn only
        // when it stands alone; the Semantics label below still states both.
        if (view.showUnreadDot && !view.showObligationBadge) {
          badged = BadgeTheme(
            data: TenturaBadgeStyles.navUnreadDot(context),
            child: Badge(
              key: dotKey,
              child: badged,
            ),
          );
        }
        if (view.showObligationBadge) {
          badged = BadgeTheme(
            data: TenturaBadgeStyles.attention(context),
            child: Badge(
              key: countKey,
              label: Text('$count'),
              child: badged,
            ),
          );
        }
        if (!view.showUnreadDot && !view.showObligationBadge) {
          return badged;
        }

        return Semantics(
          label: [
            if (view.showObligationBadge) l10n.myWorkNavBadgeObligations(count),
            if (view.showUnreadDot) l10n.activityNavBadgeNewActivity,
          ].join(', '),
          identifier: view.showUnreadDot ? 'my-work-surface-unread-dot' : null,
          excludeSemantics: true,
          child: badged,
        );
      },
    );
  }
}
