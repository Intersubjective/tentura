import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../domain/constellation_request_identity.dart';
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

  final DashboardEntry entry;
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

  String _metadata() {
    final entry = widget.entry;
    final locale = Localizations.localeOf(context).toString();
    final address = entry.request.addressLabel?.trim();
    return [
      if (entry.start case final start?)
        DateFormat.MMMEd(locale).add_Hm().format(start),
      if (address != null && address.isNotEmpty) address,
    ].join(' · ');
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
    final request = widget.entry.request;
    final full = widget.fullPage;
    final prefix = l10n.dashboardNewRequest;
    final title = request.title;
    final metadata = full ? _metadata() : '';
    final strong = TenturaText.titleSmall(tt.text);
    final label = [
      prefix,
      title,
      if (metadata.isNotEmpty) metadata,
    ].join(' · ');
    final row = TenturaListRow(
      inset: TenturaListRowInset.none,
      verticalPadding: full ? tt.iconTextGap : tt.tightGap,
      onTap: widget.open,
      semanticsLabel: label,
      leading: Padding(
        padding: EdgeInsetsDirectional.only(start: tt.avatarTextGap),
        child: full
            ? BeaconIdentityTile(
                beacon: constellationRequestAsIdentityBeacon(request),
                semanticsIncludeTitle: false,
              )
            : Icon(
                Icons.assignment_outlined,
                size: tt.iconSize,
                color: tt.info,
              ),
      ),
      title: full
          ? Row(
              children: [
                const TenturaUnreadDot(),
                SizedBox(width: tt.iconTextGap),
                Expanded(child: Text(title, style: strong)),
              ],
            )
          : Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: prefix, style: strong),
                  TextSpan(text: ' · $title', style: TenturaText.body(tt.text)),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
      subtitle: metadata.isEmpty
          ? null
          : Text(metadata, style: TenturaText.bodySmall(tt.textMuted)),
      trailing: TenturaDismissButton(
        label: '${l10n.dashboardMarkRead}: $title',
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
      child: Transform.translate(offset: Offset(_dx, 0), child: row),
    );
  }
}
