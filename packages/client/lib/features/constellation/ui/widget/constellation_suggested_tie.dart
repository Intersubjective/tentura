import 'package:flutter/material.dart';

import 'package:tentura/app/di/phantom_actions.dart';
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
  final l10n = L10n.of(context);
  final target = await showSuggestedTieSheet(
    context,
    fromName: fromName,
    targets: targets,
    create: (toId, kind) =>
        repository.createTie(fromId: fromId, toId: toId, kind: kind),
  );
  if (target == null) return;
  if (context.mounted && l10n != null) {
    showSnackBarOn(
      resolveSnackBarMessenger(context),
      text: l10n.suggestedTieSaved(target.name),
    );
  }
  await cubit.refreshAfterPhantomWrite();
}
