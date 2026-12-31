import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../bloc/field_dashboard_cubit.dart';

/// TenturaListRow with a separate dismiss action. Dismissible would animate
/// the row away before committing, racing a refresh or an immediate Undo.
class DashboardNewsRow extends StatefulWidget {
  const DashboardNewsRow({
    required this.entry,
    required this.fullPage,
    required this.open,
    required this.hasNext,
    required this.dismiss,
    super.key,
  });

  final DashboardEvent entry;
  final bool fullPage;
  final bool hasNext;
  final VoidCallback open;
  final VoidCallback dismiss;

  @override
  State<DashboardNewsRow> createState() => _DashboardNewsRowState();
}

class _DashboardNewsRowState extends State<DashboardNewsRow> {
  final _close = FocusNode();
  double _dx = 0;

  @override
  void dispose() {
    _close.dispose();
    super.dispose();
  }

  void _dismiss() {
    // Keep repeated keyboard dismissals on the next X, not the next title.
    if (_close.hasFocus && widget.hasNext) {
      _close.focusInDirection(TraversalDirection.down);
    }
    widget.dismiss();
  }

  void _reset() {
    if (_dx != 0) setState(() => _dx = 0);
  }

  void _endDrag(DragEndDetails details) {
    final threshold = math.min(72, context.size!.width * .25);
    final dismiss = _dx.abs() >= threshold;
    _reset();
    if (dismiss) widget.dismiss();
  }

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final entry = widget.entry;
    final full = widget.fullPage;
    final title = entry.title;
    final typeLabel = switch (entry.type) {
      DashboardEventType.created => l10n.dashboardNewRequest,
      DashboardEventType.closure => l10n.dashboardRequestClosed,
      DashboardEventType.enoughHelp => l10n.dashboardEnoughHelp,
    };
    final avatar = TenturaAvatar(
      sizeBucket: TenturaAvatarSize.compact,
      profile: Profile(
        id: entry.authorId,
        displayName: entry.authorName ?? '',
        image: entry.authorImage,
      ),
    );
    final badge = switch (entry.type) {
      DashboardEventType.created => avatar,
      DashboardEventType.closure => TenturaAvatarBadge.compact(
        icon: Icons.check,
        color: tt.good,
        child: avatar,
      ),
      DashboardEventType.enoughHelp => TenturaAvatarBadge.compact(
        icon: Icons.volunteer_activism_outlined,
        color: tt.eventEnoughHelp,
        child: avatar,
      ),
    };
    final dismissLabel = '${l10n.dashboardMarkRead}: $title';
    final compact = context.windowClass == WindowClass.compact;
    final row = TenturaListRow(
      inset: TenturaListRowInset.none,
      onTap: widget.open,
      semanticsLabel: '$typeLabel · $title',
      leading: Padding(
        padding: EdgeInsetsDirectional.only(start: tt.avatarTextGap),
        child: badge,
      ),
      title: Text(
        title,
        style: TenturaText.titleSmall(tt.text),
        maxLines: full ? null : 2,
        overflow: full ? null : TextOverflow.ellipsis,
      ),
      trailing: compact
          // Flutter Web drops zero-area nodes from the accessibility tree.
          // This is a separate spoken action, not an invisible touch target.
          ? Semantics(
              container: true,
              button: true,
              label: dismissLabel,
              onTap: _dismiss,
              child: SizedBox.square(dimension: tt.controlIconSize),
            )
          : TenturaDismissButton(
              label: dismissLabel,
              focusNode: _close,
              onPressed: _dismiss,
            ),
    );
    // Compete only for horizontal drags. Once won, the row's InkWell and
    // close button both lose the tap, even if the drag is then cancelled.
    return GestureDetector(
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragUpdate: (details) =>
          setState(() => _dx += details.delta.dx),
      onHorizontalDragCancel: _reset,
      onHorizontalDragEnd: _endDrag,
      child: Transform.translate(
        offset: Offset(_dx, 0),
        child: compact
            ? CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.delete): _dismiss,
                },
                child: row,
              )
            : row,
      ),
    );
  }
}
