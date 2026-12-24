import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/request_access_reason.dart';

/// Explains observer access through a related Request.
class RequestAccessReasonBanner extends StatelessWidget {
  const RequestAccessReasonBanner({
    required this.beacon,
    super.key,
  });

  final Beacon beacon;

  @visibleForTesting
  static const bodyTextKey = Key('request-access-reason-body');

  @override
  Widget build(BuildContext context) {
    if (!requestAccessViaRelated(beacon)) return const SizedBox.shrink();

    final l10n = L10n.of(context)!;
    return Padding(
      padding: EdgeInsets.only(bottom: context.tt.cardGap),
      child: TenturaNotice.card(
        icon: Icons.info_outline,
        message: l10n.requestAccessViaRelatedRequest,
        messageKey: bodyTextKey,
        messageMaxLines: 5,
      ),
    );
  }
}
