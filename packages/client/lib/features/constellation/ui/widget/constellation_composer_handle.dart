import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';

import '../bloc/constellation_composer_cubit.dart';
import '../util/layout_geometry_adapters.dart';

/// The draft has its own viewport-sized drag target, independent of zoom.
class ConstellationComposerHandle extends StatelessWidget {
  const ConstellationComposerHandle({
    required this.composer,
    required this.controller,
    super.key,
  });

  final ConstellationComposerCubit composer;
  final GraphController<NodeDetails, EdgeDetails> controller;

  @override
  Widget build(BuildContext context) {
    final hit = context.tt.buttonHeight / 2;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _CenterDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_CenterDragRecognizer>(
              _CenterDragRecognizer.new,
              (recognizer) => recognizer
                ..hits = ((local) {
                  if (composer.createCubit == null) return false;
                  final draft = controller.sceneToViewportLocal(
                    composer.state.center.offset,
                  );
                  return (local - draft).distance <= hit;
                })
                ..onDrag = ((local) => composer.moveDraft(
                  controller.viewportLocalToScene(local),
                )),
            ),
      },
    );
  }
}

/// Claim presses on the draft before the canvas can pan.
class _CenterDragRecognizer extends OneSequenceGestureRecognizer {
  late bool Function(Offset local) hits;
  late void Function(Offset local) onDrag;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!hits(event.localPosition)) {
      return;
    }
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onDrag(event.localPosition);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'composer draft centre drag';
}
