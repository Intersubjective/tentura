import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/constellation_request_identity.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/self_user_highlight.dart';

import '../../domain/entity/forwards_recipient_marker.dart';
import '../../domain/entity/node_details.dart';

class GraphNodeWidget extends StatelessWidget {
  const GraphNodeWidget({
    required this.nodeDetails,
    this.isSelf = false,
    this.isViewer = false,
    this.isOrigin = false,
    this.isFocused = false,
    this.forwardsDimmed = false,
    this.hiddenNeighborCount,
    this.connectionSemantics,
    this.onTap,
    this.onFocusChange,
    super.key,
  });

  /// [CustomPaint] key for the selection ring when [isFocused] is true.
  static const focusRingKey = ValueKey<String>('graphNodeFocusRing');

  final bool isSelf;

  /// The viewer's own live-user node (ego projection, displayName "Me"):
  /// announced with the localized [L10n.labelMe] (#601).
  final bool isViewer;
  final bool isOrigin;
  final bool isFocused;

  /// Committer / help-offerer path: off-spine nodes stay visible but muted.
  final bool forwardsDimmed;
  final int? hiddenNeighborCount;

  /// Screen-reader description of this node's connection to the viewer
  /// (e.g. "Olga → you, trust, mutual"); set on the selected node only.
  final String? connectionSemantics;
  final NodeDetails nodeDetails;
  final VoidCallback? onTap;

  /// Called when the marker gains or loses keyboard focus (#458: the Graph
  /// screen reveals a node Tab lands on).
  final ValueChanged<bool>? onFocusChange;

  static String semanticLabel(
    L10n l10n,
    NodeDetails details, {
    bool isViewer = false,
  }) {
    if (isViewer && details is UserNode) {
      return l10n.labelMe;
    }
    return switch (details) {
      UserNode(:final user) => user.displayLabel(l10n.unknownPerson),
      GenealogyUserNode(:final user) => user.displayLabel(l10n.unknownPerson),
      BeaconNode(:final beacon) => _beaconSemanticLabel(l10n, beacon),
      GenealogyDeletedNode(:final label) =>
        label.trim().isNotEmpty ? label : l10n.inviteGenealogyAnonymousNode,
      FieldPersonNode(:final person) => person.displayLabel(l10n.unknownPerson),
      FieldBeaconNode(request: final request?) =>
        request.title.trim().isEmpty ? l10n.beaconViewTitle : request.title,
      FieldBeaconNode(post: final post?) =>
        post.rootExcerpt.trim().isEmpty
            ? l10n.postCreateMenuPost
            : post.rootExcerpt,
      _ => '',
    };
  }

  /// «Post» for a Post's node (e.g. in "How this post spread", #501).
  static String _beaconSemanticLabel(L10n l10n, Beacon beacon) {
    final noun = beacon.kind == BeaconKind.post
        ? l10n.postCreateMenuPost
        : l10n.beaconViewTitle;
    final title = beacon.title.trim();
    if (title.isEmpty) {
      return noun;
    }
    return '$noun: $title';
  }

  Widget _fieldPersonAvatar(FieldPersonNode node) {
    final objectKey = node.privateAvatarObjectKey;
    Widget avatar(Profile profile) => TenturaAvatar(
      profile: profile,
      size: node.size,
      isSelf: isSelf,
      imageBuilder: objectKey == null
          ? null
          : (size, fallback) => PrivatePersonAvatar(
              objectKey: objectKey,
              size: size,
              fallback: fallback,
            ),
    );

    // The Field can mount before the viewer's live profile or in isolation.
    // Use that profile when available so the viewer does not stay at "?".
    final profileCubit = GetIt.I.maybeGet<ProfileCubit>();
    if (profileCubit == null) return avatar(node.person);
    return BlocBuilder<ProfileCubit, ProfileState>(
      bloc: profileCubit,
      buildWhen: (p, c) => p.profile != c.profile,
      builder: (_, state) {
        final live = state.profile;
        return avatar(
          live.id.isNotEmpty && live.id == node.id ? live : node.person,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final anonForwardCount = switch (nodeDetails) {
      UserNode(:final user, :final anonymousForwardCount)
          when user.id.startsWith('Ufg:') =>
        anonymousForwardCount,
      _ => null,
    };
    final hiddenCount = hiddenNeighborCount;
    final count =
        anonForwardCount ??
        (hiddenCount != null && hiddenCount > 0 ? hiddenCount : null);
    final countBadge = count == null
        ? null
        : PositionedDirectional(
            bottom: 0,
            start: 0,
            child: TenturaCountBadge(
              key: anonForwardCount == null
                  ? null
                  : ValueKey<String>('forwards_graph.anon.$count'),
              count: count,
              backgroundColor: Theme.of(context).colorScheme.primary,
            ),
          );
    final node = switch (nodeDetails) {
      final UserNode userNode => BlocBuilder<ProfileCubit, ProfileState>(
        buildWhen: (p, c) => p.profile.id != c.profile.id,
        builder: (context, state) {
          final s = nodeDetails.size;
          final tt = context.tt;
          final scheme = Theme.of(context).colorScheme;
          final isSelf = SelfUserHighlight.profileIsSelf(
            userNode.user,
            state.profile.id,
          );
          Widget core;
          if (anonForwardCount != null) {
            core = CircleAvatar(
              radius: s / 2,
              backgroundColor: scheme.surfaceContainerHighest,
              child: Icon(
                Icons.group_outlined,
                size: s * 0.45,
                color: scheme.onSurfaceVariant,
              ),
            );
          } else {
            core = TenturaAvatar(
              profile: userNode.user,
              size: s,
              isSelf: isSelf,
            );
          }
          var result = core;
          if (userNode.isHelpOfferer) {
            result = _HelpOffererRing(size: s, child: result);
          }
          final markerLabel = forwardsRecipientMarkerAbbreviation(
            userNode.forwardsRecipientMarker,
          );
          final marker = markerLabel == null
              ? null
              : PositionedDirectional(
                  // Leave space for the glyph's fractional bounds at this edge.
                  top: countBadge == null ? null : s + TenturaSpacing.tight,
                  bottom: countBadge == null ? -TenturaSpacing.tight : null,
                  start: 0,
                  end: 0,
                  child: Text(
                    markerLabel,
                    key: ValueKey<String>('forwards_graph.marker.$markerLabel'),
                    textAlign: TextAlign.center,
                    style: TenturaText.labelSmall(scheme.primary),
                    textHeightBehavior: countBadge == null
                        ? null
                        : const TextHeightBehavior(
                            applyHeightToFirstAscent: false,
                          ),
                  ),
                );
          final fwdOn = userNode.forwardsShowForwardedOn
              ? PositionedDirectional(
                  top: -TenturaSpacing.tight,
                  end: -TenturaSpacing.tight,
                  child: Icon(
                    Icons.forward,
                    size: tt.iconSize * 0.65,
                    color: tt.good,
                  ),
                )
              : null;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              result,
              ?marker,
              ?fwdOn,
              if (anonForwardCount != null) ?countBadge,
            ],
          );
        },
      ),
      final BeaconNode beaconNode => BeaconIdentityTile(
        beacon: beaconNode.beacon,
        size: nodeDetails.size,
      ),
      final GenealogyUserNode genealogyUser => TenturaAvatar(
        profile: genealogyUser.user,
        size: nodeDetails.size,
        isSelf: isSelf,
      ),
      final GenealogyDeletedNode _ => CircleAvatar(
        radius: nodeDetails.size / 2,
        child: Icon(
          Icons.person_off_outlined,
          size: nodeDetails.size * 0.45,
        ),
      ),
      final FieldPersonNode details => _fieldPersonAvatar(details),
      FieldBeaconNode(request: final request?) when request.isPlaceholder =>
        CircleAvatar(
          radius: nodeDetails.size / 2,
          child: Icon(Icons.lock_outline, size: nodeDetails.size * 0.45),
        ),
      FieldBeaconNode(request: final request?) => BeaconIdentityTile(
        beacon: constellationRequestAsIdentityBeacon(request),
        size: nodeDetails.size,
      ),
      FieldPhantomNode(
        phantom: Phantom(:final privateAvatarObjectKey, :final emoji),
      ) =>
        PrivatePersonAvatar(
          objectKey: privateAvatarObjectKey,
          size: nodeDetails.size,
          fallback: CircleAvatar(
            radius: nodeDetails.size / 2,
            backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
            child: switch (emoji) {
              final emoji? when emoji.isNotEmpty => Text(emoji),
              _ => Icon(Icons.person_outline, size: nodeDetails.size / 2),
            },
          ),
        ),
      FieldPhantomNode() => CircleAvatar(
        radius: nodeDetails.size / 2,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        child: Icon(Icons.person_outline, size: nodeDetails.size / 2),
      ),
      FieldBeaconNode() || FieldDraftNode() => CircleAvatar(
        radius: nodeDetails.size / 2,
        child: Icon(
          Icons.chat_bubble_outline,
          size: nodeDetails.size * 0.45,
        ),
      ),
    };
    final useSquareFocus =
        nodeDetails is BeaconNode || nodeDetails is FieldBeaconNode;
    var decorated = isOrigin && !isSelf
        ? _OriginRing(size: nodeDetails.size, child: node)
        : node;
    // Focus is outermost so selection stays visible; painter is inset so it
    // does not coincide with self / origin / help-offerer rings.
    if (isFocused) {
      decorated = _FocusRing(
        size: nodeDetails.size,
        square: useSquareFocus,
        child: decorated,
      );
    }
    if (forwardsDimmed && !isFocused) {
      decorated = Opacity(
        opacity: 0.55,
        child: decorated,
      );
    }
    final widget = SizedBox.square(
      dimension: nodeDetails.size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: decorated),
          if (anonForwardCount == null) ?countBadge,
        ],
      ),
    );
    if (onTap == null) {
      return widget;
    }
    // One focusable button node per marker (#391): Tab lands on it (the
    // app-level focus ring outlines it), and Space / Enter / numpad Enter do
    // what a tap does. On web Enter maps to ButtonActivateIntent, elsewhere to
    // ActivateIntent, so both are handled.
    void activate() => onTap!();
    return Semantics(
      container: true,
      button: true,
      selected: isFocused,
      label: semanticLabel(l10n, nodeDetails, isViewer: isViewer),
      value: connectionSemantics,
      onTap: onTap,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onFocusChange: onFocusChange,
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              activate();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTap: onTap,
          excludeFromSemantics: true,
          child: ExcludeSemantics(
            child: widget,
          ),
        ),
      ),
    );
  }
}

/// Selection ring for the node that owns [GraphState.focus] / the action panel.
///
/// Always inset so it remains readable under self halo, origin, or help-offerer
/// rings that paint at the outer radius.
class _FocusRing extends StatelessWidget {
  const _FocusRing({
    required this.size,
    required this.child,
    this.square = false,
  });

  final double size;
  final Widget child;
  final bool square;

  @override
  Widget build(BuildContext context) {
    final color = context.fieldColors.selectionRing;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: child),
          IgnorePointer(
            child: CustomPaint(
              key: GraphNodeWidget.focusRingKey,
              painter: _FocusRingPainter(color: color, square: square),
            ),
          ),
        ],
      ),
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  _FocusRingPainter({required this.color, required this.square});

  final Color color;
  final bool square;

  static const stroke = 3.0;
  static const inset = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..isAntiAlias = true;
    if (square) {
      final radius = size.shortestSide * 0.2;
      final rect = Rect.fromLTWH(
        inset + stroke / 2,
        inset + stroke / 2,
        size.width - (inset + stroke / 2) * 2,
        size.height - (inset + stroke / 2) * 2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        paint,
      );
      return;
    }
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - stroke / 2 - inset;
    canvas.drawCircle(c, r, paint);
  }

  @override
  bool shouldRepaint(covariant _FocusRingPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.square != square;
}

/// Distinct primary ring for the graph origin (ego / genealogy viewer).
class _OriginRing extends StatelessWidget {
  const _OriginRing({required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: child),
          IgnorePointer(
            child: CustomPaint(
              painter: _OriginRingPainter(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _OriginRingPainter extends CustomPainter {
  _OriginRingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.0;
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - stroke / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..isAntiAlias = true;
    canvas.drawCircle(c, r, paint);
  }

  @override
  bool shouldRepaint(covariant _OriginRingPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Distinct accent ring for users who offered help for the focused beacon
/// (forwards graph). Drawn outside the avatar so it does not collide with the
/// self-user ring (which uses [ColorScheme.primary]).
class _HelpOffererRing extends StatelessWidget {
  const _HelpOffererRing({required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final color = context.fieldColors.edgeHelp;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: child),
          IgnorePointer(
            child: CustomPaint(
              painter: _HelpOffererRingPainter(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpOffererRingPainter extends CustomPainter {
  _HelpOffererRingPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.0;
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - stroke / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..isAntiAlias = true;
    canvas.drawCircle(c, r, paint);
  }

  @override
  bool shouldRepaint(covariant _HelpOffererRingPainter oldDelegate) =>
      oldDelegate.color != color;
}
