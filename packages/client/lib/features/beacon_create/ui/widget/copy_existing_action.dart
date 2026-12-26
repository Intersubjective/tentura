import 'package:flutter/widgets.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';

import 'copy_source_picker_sheet.dart';

/// «Copy an existing one» in the menu of a blank create form: picks a source
/// of [kind] and hands its ID to [onSelected]. Dismissing the picker does
/// nothing.
Future<void> pickCopySource(
  BuildContext context, {
  required BeaconKind kind,
  required Future<void> Function(BuildContext context, String sourceId)
  onSelected,
}) async {
  final sourceId = await showCopySourcePickerSheet(context, kind: kind);
  if (sourceId == null || !context.mounted) return;
  await onSelected(context, sourceId);
}
