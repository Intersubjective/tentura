import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

typedef _MyWorkNavBadgeView = ({
  int obligationCount,
  bool showObligationBadge,
  bool showUnreadDot,
});

/// Requests tab icon with independent obligation and unread markers.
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
        final icon = Icon(selected ? Icons.work : Icons.work_outline);
        if (!view.showObligationBadge && !view.showUnreadDot) return icon;

        final Widget badged;
        if (view.showObligationBadge) {
          final tt = context.tt;
          // Lay the markers out inside the navigation indicator slot. Material
          // Badge's anchored count grows past the icon and can leave the tile.
          badged = SizedBox.fromSize(
            size: tt.navIndicatorSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                icon,
                Positioned.fill(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: tt.tightGap,
                    children: [
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: BadgeTheme(
                            data: TenturaBadgeStyles.attention(context),
                            child: Badge(key: countKey, label: Text('$count')),
                          ),
                        ),
                      ),
                      if (view.showUnreadDot) const Badge(key: dotKey),
                    ],
                  ),
                ),
              ],
            ),
          );
        } else {
          badged = Badge(key: dotKey, child: icon);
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
