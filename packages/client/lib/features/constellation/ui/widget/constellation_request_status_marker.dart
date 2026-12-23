import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../domain/entity/constellation_anchor_projection.dart';

String constellationPinStateLabel(L10n l10n, String? pinState) =>
    switch (pinState) {
      'unpublished' => l10n.constellationPinUnpublished,
      'deleted' || 'tombstone' => l10n.constellationPinDeleted,
      'accountDeleted' => l10n.constellationPinAccountDeleted,
      'blockedByMe' => l10n.constellationPinBlocked,
      _ => l10n.constellationPinNoAccess,
    };

String constellationPinStateExplanation(L10n l10n, String? pinState) =>
    switch (pinState) {
      'unpublished' => l10n.constellationPinUnpublishedExplanation,
      'deleted' || 'tombstone' => l10n.constellationPinDeletedExplanation,
      'accountDeleted' => l10n.constellationPinAccountDeletedExplanation,
      'blockedByMe' => l10n.constellationPinBlockedExplanation,
      _ => l10n.constellationPinNoAccessExplanation,
    };

/// Validated constellation request status presentation (C2 / D status table).
@immutable
class ConstellationRequestStatusPresentation {
  const ConstellationRequestStatusPresentation({
    required this.rawStatus,
    required this.status,
    required this.icon,
    required this.color,
    required this.label,
  });

  final int rawStatus;
  final BeaconStatus status;
  final IconData icon;
  final Color color;
  final String label;
}

/// Rejects unknown raw statuses before mapping; never paints unknown as Open.
ConstellationRequestStatusPresentation? constellationRequestStatusPresentation({
  required int rawStatus,
  required L10n l10n,
  required TenturaTokens tt,
  Color? primary,
}) {
  if (!isKnownConstellationBeaconStatus(rawStatus) &&
      rawStatus != 1 &&
      rawStatus != 3) {
    return null;
  }
  final status = BeaconStatus.fromSmallint(rawStatus);
  return switch (status) {
    BeaconStatus.open => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.circle_outlined,
      color: tt.border,
      label: l10n.constellationRequestStatusOpen,
    ),
    BeaconStatus.needsMoreHelp => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.person_add_alt_1_outlined,
      color: tt.warn,
      label: l10n.constellationRequestStatusNeedsMoreHelp,
    ),
    BeaconStatus.enoughHelp => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.check,
      color: tt.good,
      label: l10n.constellationRequestStatusEnoughHelp,
    ),
    BeaconStatus.reviewOpen => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.schedule,
      color: primary ?? tt.info,
      label: l10n.constellationRequestStatusWrappingUp,
    ),
    BeaconStatus.cancelled => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.cancel_outlined,
      color: tt.textMuted,
      label: l10n.beaconLifecycleCancelled,
    ),
    BeaconStatus.draft => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.edit_outlined,
      color: tt.textMuted,
      label: l10n.constellationPinUnpublished,
    ),
    BeaconStatus.closed => ConstellationRequestStatusPresentation(
      rawStatus: rawStatus,
      status: status,
      icon: Icons.task_alt,
      color: tt.textMuted,
      label: l10n.constellationRequestStatusClosed,
    ),
    _ => null,
  };
}

/// Shared status + independent pin markers for map, text, and legend.
class ConstellationRequestStatusMarker extends StatelessWidget {
  const ConstellationRequestStatusMarker({
    required this.rawStatus,
    required this.isPinned,
    this.showStatus = true,
    this.showPin = true,
    this.showStatusTooltip = false,
    this.iconSize,
    super.key,
  });

  final int? rawStatus;
  final bool isPinned;
  final bool showStatus;
  final bool showPin;
  final bool showStatusTooltip;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final l10n = L10n.of(context)!;
    final size = iconSize ?? tt.iconSize * 0.85;
    final children = <Widget>[];

    if (showStatus && rawStatus != null) {
      final presentation = constellationRequestStatusPresentation(
        rawStatus: rawStatus!,
        l10n: l10n,
        tt: tt,
        primary: Theme.of(context).colorScheme.primary,
      );
      if (presentation != null) {
        Widget statusIcon = Semantics(
          key: TestIds.key(TestIds.constellationRequestStatusMarker),
          label: presentation.label,
          child: Icon(
            presentation.icon,
            size: size,
            color: presentation.color,
          ),
        );
        if (showStatusTooltip) {
          statusIcon = Tooltip(
            message: presentation.label,
            child: statusIcon,
          );
        }
        children.add(statusIcon);
      }
    }

    if (showPin && isPinned) {
      if (children.isNotEmpty) {
        children.add(SizedBox(width: tt.tightGap / 2));
      }
      children.add(
        Semantics(
          identifier: TestIds.constellationPinMarker,
          key: TestIds.key(TestIds.constellationPinMarker),
          label: l10n.constellationPinMarkerSemantics,
          child: Icon(
            Icons.push_pin,
            size: size,
            color: tt.info,
          ),
        ),
      );
    }

    if (children.isEmpty) {
      return const SizedBox.shrink();
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

/// Semantics fragments for text/list rows (status + optional pin).
List<String> constellationRequestMarkerSemantics({
  required L10n l10n,
  required TenturaTokens tt,
  required int? rawStatus,
  required bool isPinned,
}) {
  final parts = <String>[];
  if (rawStatus != null) {
    final presentation = constellationRequestStatusPresentation(
      rawStatus: rawStatus,
      l10n: l10n,
      tt: tt,
    );
    if (presentation != null) {
      parts.add(presentation.label);
    }
  }
  if (isPinned) {
    parts.add(l10n.constellationPinMarkerSemantics);
  }
  return parts;
}

/// Scene-space overhang for top-corner pin/status badges (see UI-14).
double constellationMarkerBadgeOverhang(TenturaTokens tt) {
  final badgeDiameter = tt.iconSize * 0.85 + 2 * tt.tightGap;
  return badgeDiameter / 3;
}

/// Single-glyph map badge (pin or request status); row widget stays for text/legend.
class ConstellationMarkerBadge extends StatelessWidget {
  const ConstellationMarkerBadge._({
    required this.child,
    required this.semanticsLabel,
    required this.semanticsKey,
    this.semanticsIdentifier,
  });

  factory ConstellationMarkerBadge.pin({
    required L10n l10n,
    required TenturaTokens tt,
    required ColorScheme scheme,
  }) {
    final size = tt.iconSize * 0.85;
    return ConstellationMarkerBadge._(
      semanticsKey: TestIds.key(TestIds.constellationPinMarker),
      semanticsIdentifier: TestIds.constellationPinMarker,
      semanticsLabel: l10n.constellationPinMarkerSemantics,
      child: _badgeShell(
        scheme: scheme,
        tt: tt,
        child: Icon(
          Icons.push_pin,
          size: size,
          color: tt.info,
        ),
      ),
    );
  }

  factory ConstellationMarkerBadge.status({
    required int rawStatus,
    required L10n l10n,
    required TenturaTokens tt,
    required ColorScheme scheme,
  }) {
    final presentation = constellationRequestStatusPresentation(
      rawStatus: rawStatus,
      l10n: l10n,
      tt: tt,
      primary: scheme.primary,
    );
    if (presentation == null) {
      return const ConstellationMarkerBadge._(
        semanticsKey: null,
        semanticsLabel: '',
        child: SizedBox.shrink(),
      );
    }
    final size = tt.iconSize * 0.85;
    return ConstellationMarkerBadge._(
      semanticsKey: TestIds.key(TestIds.constellationRequestStatusMarker),
      semanticsLabel: presentation.label,
      child: _badgeShell(
        scheme: scheme,
        tt: tt,
        child: Icon(
          presentation.icon,
          size: size,
          color: presentation.color,
        ),
      ),
    );
  }

  factory ConstellationMarkerBadge.pinState({
    required String? pinState,
    required L10n l10n,
    required TenturaTokens tt,
    required ColorScheme scheme,
  }) => ConstellationMarkerBadge._(
    semanticsKey: ValueKey('constellation.pin_state.$pinState'),
    semanticsLabel: constellationPinStateLabel(l10n, pinState),
    child: _badgeShell(
      scheme: scheme,
      tt: tt,
      child: Icon(
        pinState == 'blockedByMe' ? Icons.block : Icons.lock_outline,
        size: tt.iconSize * 0.85,
        color: tt.textMuted,
      ),
    ),
  );

  final Widget child;
  final String semanticsLabel;
  final Key? semanticsKey;
  final String? semanticsIdentifier;

  static Widget _badgeShell({
    required ColorScheme scheme,
    required TenturaTokens tt,
    required Widget child,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: tt.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.all(tt.tightGap),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (semanticsKey == null) {
      return child;
    }
    return Semantics(
      identifier: semanticsIdentifier,
      key: semanticsKey,
      label: semanticsLabel,
      child: child,
    );
  }
}
