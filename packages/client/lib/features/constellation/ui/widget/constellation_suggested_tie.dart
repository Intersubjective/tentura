import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_pattern.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/phantoms/ui/widget/suggested_tie_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/constellation_cubit.dart';

Future<void> suggestFieldTie(
  BuildContext context,
  ConstellationCubit cubit, {
  required String fromId,
  required String fromName,
}) async {
  final targets = <SuggestedTieTarget>[
    for (final node in cubit.graphController.nodes)
      if (node.id != fromId)
        if (node case FieldPhantomNode(:final phantom))
          (id: phantom.id, name: phantom.displayName, hasAccount: false)
        else if (node case FieldPersonNode(:final person)
            when fromId != cubit.viewerId &&
                !const {'tombstone', 'blockedByMe'}.contains(
                  cubit.fieldPersonById(person.id)?.pinState,
                ))
          (id: person.id, name: person.shownName, hasAccount: true),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final repository = PhantomActions();
  final l10n = L10n.of(context)!;
  final existing = <String, List<String>>{};
  for (final row in _tiesFor(cubit, l10n, fromId)) {
    (existing[row.otherId] ??= []).add(row.label);
  }
  final target = await showSuggestedTieSheet(
    context,
    existing: existing,
    fromName: fromName,
    targets: targets,
    create: (toId, kind) =>
        repository.createTie(fromId: fromId, toId: toId, kind: kind),
  );
  if (target == null) return;
  if (context.mounted) {
    showSnackBarOn(
      resolveSnackBarMessenger(context),
      text: l10n.suggestedTieSaved(target.name),
    );
  }
  await cubit.refreshAfterPhantomWrite();
}

typedef _TieRow = ({
  String id,
  String otherId,
  String name,
  String label,
  bool mine,
});

Iterable<_TieRow> _tiesFor(
  ConstellationCubit cubit,
  L10n l10n,
  String personId,
) sync* {
  final field = cubit.state.field;
  if (field == null || field.ties.isEmpty) return;
  final placeholders = {
    for (final p in field.mapPlaceholders) p.id: p.displayName,
  };
  String? name(String id) =>
      placeholders[id] ?? cubit.profileForPersonId(id)?.shownName;
  for (final tie in field.ties) {
    if (tie.fromId != personId && tie.toId != personId) continue;
    final from = name(tie.fromId);
    final to = name(tie.toId);
    if (from == null || to == null) continue;
    yield (
      id: tie.id,
      otherId: tie.fromId == personId ? tie.toId : tie.fromId,
      name: tie.fromId == personId ? to : from,
      label: suggestedTieLabel(l10n, tie.kind, from, to),
      mine: field.ownTieIds.contains(tie.id),
    );
  }
}

Widget? fieldTieSection(
  BuildContext context,
  ConstellationCubit cubit,
  String personId, {
  String? otherId,
}) {
  final l10n = L10n.of(context)!;
  final rows = _tiesFor(
    cubit,
    l10n,
    personId,
  ).where((row) => otherId == null || row.otherId == otherId).toList();
  if (rows.isEmpty) return null;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TenturaSectionHeader(
        spacing: SectionSpacing.separated,
        label: l10n.suggestedTieHeading,
      ),
      for (final row in rows)
        TenturaListRow(
          inset: TenturaListRowInset.none,
          title: Text(row.name),
          subtitle: Text(row.label),
          trailing: !row.mine
              ? null
              : IconButton(
                  tooltip: l10n.suggestedTieDelete,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final confirmed = await TenturaConfirmDialog.show(
                      context: context,
                      title: l10n.suggestedTieDelete,
                      content: '${row.name} · ${row.label}',
                      cancelLabel: l10n.buttonCancel,
                      confirmLabel: l10n.buttonDelete,
                    );
                    if (confirmed != true || !context.mounted) return;
                    try {
                      await PhantomActions().deleteTie(row.id);
                    } on Exception {
                      if (context.mounted) {
                        showSnackBarOn(
                          resolveSnackBarMessenger(context),
                          text: l10n.suggestedTieDeleteError,
                        );
                      }
                      return;
                    }
                    if (otherId != null && context.mounted) {
                      Navigator.of(context).pop();
                    }
                    if (!cubit.isClosed) await cubit.refreshAfterPhantomWrite();
                  },
                ),
        ),
    ],
  );
}

/// Pick the nearest painted dotted segment. Multiple kinds between the same
/// endpoints share the stroke, so offer all of them in the selection sheet.
bool selectFieldTieAt(
  BuildContext context,
  ConstellationCubit cubit,
  Offset scene,
) {
  final graph = cubit.graphController;
  final snapshot = graph.renderSnapshot;
  var nearest = kMinInteractiveDimension / 2 / graph.cameraScale;
  EdgeDetails? selected;
  for (final edge in graph.edges) {
    if (edge.pattern != GraphEdgePattern.dotted) continue;
    final start = snapshot.resolvePosition(edge.source.graphNodeId);
    final end = snapshot.resolvePosition(edge.destination.graphNodeId);
    if (start == null || end == null) continue;
    final delta = Offset(end.x - start.x, end.y - start.y);
    if (delta.distanceSquared == 0) continue;
    final offset = scene - Offset(start.x, start.y);
    final t =
        (offset.dx * delta.dx + offset.dy * delta.dy) / delta.distanceSquared;
    if (t < 0 || t > 1) continue;
    final distance = (offset - delta * t).distance;
    // At crossings or overlaps, prefer the last (topmost) stroke.
    if (distance <= nearest) {
      nearest = distance;
      selected = edge;
    }
  }
  final edge = selected;
  if (edge == null) return false;
  unawaited(
    showTenturaAdaptiveSheet<void>(
      context: context,
      builder: (context) => SingleChildScrollView(
        padding: context.tt.cardPadding,
        child: fieldTieSection(
          context,
          cubit,
          edge.source.id,
          otherId: edge.destination.id,
        ),
      ),
    ),
  );
  return true;
}
