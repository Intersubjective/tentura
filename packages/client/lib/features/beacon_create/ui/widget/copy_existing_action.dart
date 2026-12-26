import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'copy_source_picker_sheet.dart';

/// «Copy an existing one» on a blank create form: picks a source of [kind]
/// and hands its ID to [onSelected]. Dismissing the picker does nothing.
class CopyExistingAction extends StatelessWidget {
  const CopyExistingAction({
    required this.kind,
    required this.onSelected,
    super.key,
  });

  final BeaconKind kind;
  final Future<void> Function(BuildContext context, String sourceId) onSelected;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TenturaTextAction(
      label: L10n.of(context)!.copyExistingAction,
      flushStart: true,
      onPressed: () =>
          unawaited(pick(context, kind: kind, onSelected: onSelected)),
    ),
  );

  /// The action itself, for a composer that offers it from its menu.
  static Future<void> pick(
    BuildContext context, {
    required BeaconKind kind,
    required Future<void> Function(BuildContext context, String sourceId)
    onSelected,
  }) async {
    final sourceId = await showCopySourcePickerSheet(context, kind: kind);
    if (sourceId == null || !context.mounted) return;
    await onSelected(context, sourceId);
  }
}
