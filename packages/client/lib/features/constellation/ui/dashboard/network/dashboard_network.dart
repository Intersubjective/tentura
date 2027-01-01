import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/one_node_button.dart';

import '../../../domain/constellation_request_identity.dart';
import '../../bloc/field_dashboard_cubit.dart';
import '../../widget/constellation_field_item_actions.dart';
import '../dashboard_actions.dart';
import '../dashboard_participants.dart';

part 'network_carousel.dart';
part 'network_list.dart';

/// Network slot and its All route share the same Field session and actions.
class DashboardNetwork extends StatelessWidget {
  const DashboardNetwork({
    required this.state,
    required this.actions,
    this.fullPage = false,
    super.key,
  });

  final FieldDashboard state;
  final DashboardActions actions;
  final bool fullPage;

  @override
  Widget build(BuildContext context) {
    if (fullPage) return _networkList(context, state, actions);
    if (state.carousel.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final peek = constraints.maxWidth < 400 && state.carousel.length > 1;
        return _NetworkCarousel(
          // Recreate the pager at the cubit's clamped page when its extent changes.
          key: ValueKey((actions.cubit, peek, state.carousel.length)),
          state: state,
          contentWidth: constraints.maxWidth * (peek ? .96 : 1),
          actions: actions,
          peek: peek,
        );
      },
    );
  }
}

extension _NetworkEntry on DashboardEntry {
  String get address => request.addressLabel?.trim() ?? '';
  String get name => author?.displayName?.trim() ?? '';

  String when(BuildContext context) {
    final from = start;
    if (from == null) return '';
    final locale = Localizations.localeOf(context).toString();
    final time = DateFormat.jm(locale);
    final until = request.endAt?.toLocal();
    final range =
        until != null && until.isAfter(from) && DateUtils.isSameDay(from, until)
        ? '${time.format(from)}–${time.format(until)}'
        : time.format(from);
    return '${DateFormat.MMMEd(locale).format(from)} · $range';
  }

  Widget cover(double size) => BeaconIdentityTile(
    beacon: constellationRequestAsIdentityBeacon(request),
    semanticsIncludeTitle: false,
    size: size,
  );

  Widget? badge(L10n l10n) => isNew
      ? TenturaStatusPill(l10n.dashboardNew, tone: TenturaTone.info)
      : null;
}

Widget _hideButton(DashboardEntry entry, DashboardActions actions) =>
    SizedBox.square(
      dimension: kMinInteractiveDimension,
      child: Builder(
        builder: (context) => IconButton(
          tooltip: L10n.of(context)!.hideRequest,
          onPressed: () => hideFieldItem(
            context,
            hideCase: actions.cubit.hideCase,
            beaconId: entry.id,
          ),
          icon: const Icon(Icons.close),
        ),
      ),
    );
