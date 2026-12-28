import 'package:flutter/material.dart';

import 'tentura_colors.dart';

/// Colours for the Field canvas and its graph legend.
///
/// The opaque contour line blends the surface towards its foreground, keeping
/// its contrast low enough to sit underneath the foreground marks.
@immutable
class TenturaFieldColors extends ThemeExtension<TenturaFieldColors> {
  const TenturaFieldColors({
    required this.line,
    required this.selectionRing,
    required this.trust,
    required this.viewer,
    required this.edgeForward,
    required this.edgeHelp,
    required this.edgeDraft,
    required this.edgeAttachment,
    required this.edgeGrewFrom,
    required this.labelPlate,
    required this.labelPlateHairline,
    required this.minimapViewport,
    required this.minimapDot,
    required this.minimapViewer,
    required this.activityGlow,
  });

  factory TenturaFieldColors.fromScheme(
    ColorScheme scheme, {
    Color? good,
    Color? card,
    Color? photoHairline,
    Color? activityGlow,
  }) {
    final palette = scheme.brightness == Brightness.dark
        ? TenturaColorPalette.dark
        : TenturaColorPalette.light;
    final positive = good ?? palette.good;
    return TenturaFieldColors(
      line: Color.lerp(
        scheme.surface,
        scheme.onSurface,
        scheme.brightness == Brightness.dark ? _inkDark : _inkLight,
      )!,
      selectionRing: scheme.primary,
      trust: scheme.primary,
      viewer: positive,
      edgeForward: positive,
      edgeHelp: positive,
      edgeDraft: positive,
      edgeAttachment: scheme.primary,
      edgeGrewFrom: scheme.primary,
      labelPlate: card ?? palette.card,
      labelPlateHairline: photoHairline ?? palette.photoHairline,
      minimapViewport: scheme.primary,
      minimapDot: scheme.primary,
      minimapViewer: scheme.primary,
      activityGlow: activityGlow ?? palette.activityGlow,
    );
  }

  /// The shared unread sprite is tinted at draw time in both themes.
  static const unreadGlowMask = Colors.white;

  static const _inkLight = 0.08;
  static const _inkDark = 0.065;

  final Color line;
  final Color selectionRing;
  final Color trust;
  final Color viewer;
  final Color edgeForward;
  final Color edgeHelp;
  final Color edgeDraft;
  final Color edgeAttachment;
  final Color edgeGrewFrom;
  final Color labelPlate;
  final Color labelPlateHairline;
  final Color minimapViewport;
  final Color minimapDot;
  final Color minimapViewer;
  final Color activityGlow;

  @override
  TenturaFieldColors copyWith({
    Color? line,
    Color? selectionRing,
    Color? trust,
    Color? viewer,
    Color? edgeForward,
    Color? edgeHelp,
    Color? edgeDraft,
    Color? edgeAttachment,
    Color? edgeGrewFrom,
    Color? labelPlate,
    Color? labelPlateHairline,
    Color? minimapViewport,
    Color? minimapDot,
    Color? minimapViewer,
    Color? activityGlow,
  }) => TenturaFieldColors(
    line: line ?? this.line,
    selectionRing: selectionRing ?? this.selectionRing,
    trust: trust ?? this.trust,
    viewer: viewer ?? this.viewer,
    edgeForward: edgeForward ?? this.edgeForward,
    edgeHelp: edgeHelp ?? this.edgeHelp,
    edgeDraft: edgeDraft ?? this.edgeDraft,
    edgeAttachment: edgeAttachment ?? this.edgeAttachment,
    edgeGrewFrom: edgeGrewFrom ?? this.edgeGrewFrom,
    labelPlate: labelPlate ?? this.labelPlate,
    labelPlateHairline: labelPlateHairline ?? this.labelPlateHairline,
    minimapViewport: minimapViewport ?? this.minimapViewport,
    minimapDot: minimapDot ?? this.minimapDot,
    minimapViewer: minimapViewer ?? this.minimapViewer,
    activityGlow: activityGlow ?? this.activityGlow,
  );

  @override
  TenturaFieldColors lerp(
    ThemeExtension<TenturaFieldColors>? other,
    double t,
  ) {
    if (other is! TenturaFieldColors || t <= 0) return this;
    if (t >= 1) return other;
    return TenturaFieldColors(
      line: _blend(line, other.line, t),
      selectionRing: _blend(selectionRing, other.selectionRing, t),
      trust: _blend(trust, other.trust, t),
      viewer: _blend(viewer, other.viewer, t),
      edgeForward: _blend(edgeForward, other.edgeForward, t),
      edgeHelp: _blend(edgeHelp, other.edgeHelp, t),
      edgeDraft: _blend(edgeDraft, other.edgeDraft, t),
      edgeAttachment: _blend(edgeAttachment, other.edgeAttachment, t),
      edgeGrewFrom: _blend(edgeGrewFrom, other.edgeGrewFrom, t),
      labelPlate: _blend(labelPlate, other.labelPlate, t),
      labelPlateHairline: _blend(
        labelPlateHairline,
        other.labelPlateHairline,
        t,
      ),
      minimapViewport: _blend(minimapViewport, other.minimapViewport, t),
      minimapDot: _blend(minimapDot, other.minimapDot, t),
      minimapViewer: _blend(minimapViewer, other.minimapViewer, t),
      activityGlow: _blend(activityGlow, other.activityGlow, t),
    );
  }

  static Color _blend(Color from, Color to, double t) =>
      Color.lerp(from, to, t)!;

  Object get _roles => (
    line,
    selectionRing,
    trust,
    viewer,
    edgeForward,
    edgeHelp,
    edgeDraft,
    edgeAttachment,
    edgeGrewFrom,
    labelPlate,
    labelPlateHairline,
    minimapViewport,
    minimapDot,
    minimapViewer,
    activityGlow,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TenturaFieldColors && _roles == other._roles;

  @override
  int get hashCode => _roles.hashCode;
}

extension TenturaFieldColorsX on BuildContext {
  TenturaFieldColors get fieldColors =>
      Theme.of(this).extension<TenturaFieldColors>()!;
}
