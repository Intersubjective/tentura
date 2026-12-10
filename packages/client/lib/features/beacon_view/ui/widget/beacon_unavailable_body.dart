import 'package:flutter/material.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/deep_link_unavailable_body.dart';

import '../bloc/beacon_view_state.dart';

class BeaconUnavailableBody extends StatelessWidget {
  const BeaconUnavailableBody({
    required this.load,
    required this.onRetry,
    required this.onGoBack,
    super.key,
  });

  final BeaconViewLoad load;
  final VoidCallback onRetry;
  final VoidCallback onGoBack;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final footer = switch (load) {
      BeaconViewUnavailable(authorName: final String name) => TenturaMetaText(
        l10n.beaconViewAuthorLine(name),
      ),
      _ => null,
    };
    return DeepLinkUnavailableBody(
      title: l10n.beaconHudBeaconUnavailable,
      body: l10n.beaconViewUnavailableBody,
      onRetry: onRetry,
      onGoBack: onGoBack,
      footer: footer,
    );
  }
}
