import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/rendering.dart';

import '../util/constellation_activity_timeline.dart';
import 'constellation_activity_look.dart';
import 'constellation_activity_mesh.dart';

/// Draws the active impulses of [timeline] and repaints when it changes.
class ConstellationActivityPainter extends CustomPainter {
  ConstellationActivityPainter({required this.timeline, required this.look})
    : super(repaint: timeline.repaint);

  final ConstellationActivityTimeline timeline;
  final ConstellationActivityLook look;

  /// As the latest [paint] drew it.
  final mesh = ConstellationActivityMesh();

  @override
  void paint(Canvas canvas, Size size) {
    if (!timeline.isAnimating) return;
    mesh.update(timeline, look);
    // One call is enough where the rims are blended like the rest.
    final split = look.lightBlendMode == BlendMode.srcOver
        ? 0
        : mesh.rimIndexCount;
    _draw(canvas, 0, split, BlendMode.srcOver);
    _draw(canvas, split, mesh.indexCount, look.lightBlendMode);
  }

  /// Draws the triangles of the indices from [begin] to [end].
  void _draw(Canvas canvas, int begin, int end, BlendMode blendMode) {
    // Without indices the vertices themselves would be read as triangles.
    if (begin == end) return;
    final vertices = Vertices.raw(
      VertexMode.triangles,
      Float32List.sublistView(mesh.positions, 0, 2 * mesh.vertexCount),
      colors: Int32List.sublistView(mesh.colors, 0, mesh.vertexCount),
      indices: Uint16List.sublistView(mesh.indices, begin, end),
    );
    // `dst` takes the colours of the vertices, not that of the paint.
    canvas.drawVertices(
      vertices,
      BlendMode.dst,
      Paint()..blendMode = blendMode,
    );
    vertices.dispose();
  }

  @override
  bool shouldRepaint(ConstellationActivityPainter oldDelegate) =>
      oldDelegate.timeline != timeline || oldDelegate.look != look;
}
