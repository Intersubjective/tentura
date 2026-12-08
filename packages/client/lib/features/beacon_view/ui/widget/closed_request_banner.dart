import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Persistent, non-dismissible status card when a request is closed (status 6).
class ClosedRequestBanner extends StatelessWidget {
  const ClosedRequestBanner({
    required this.beacon,
    super.key,
  });

  final Beacon beacon;

  @override
  Widget build(BuildContext context) {
    if (beacon.status != BeaconStatus.closed) {
      return const SizedBox.shrink();
    }

    final l10n = L10n.of(context)!;
    return Padding(
      padding: EdgeInsets.only(bottom: context.tt.cardGap),
      child: TenturaNotice.card(
        icon: Icons.lock_outline,
        title: l10n.requestClosedBannerTitle,
        message: l10n.requestClosedBannerBody,
      ),
    );
  }
}
