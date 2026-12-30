import 'package:flutter/widgets.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_create_sheet.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

const omittedInitialName = Object();

/// Preserve the distinction between omitting the name and passing null.
Future<void> Function(BuildContext) bindAddPerson({
  required ConstellationAnchorPosition? position,
  required Future<void> Function(BuildContext) onImportContacts,
  Object? initialName = omittedInitialName,
  Future<void> Function()? onSaved,
  Future<void> Function(String)? onPersonCreated,
}) {
  if (identical(initialName, omittedInitialName)) {
    return (context) => showAddPerson(
      context,
      position: position,
      onImportContacts: onImportContacts,
      onSaved: onSaved,
      onPersonCreated: onPersonCreated,
    );
  }
  return (context) => showAddPerson(
    context,
    position: position,
    onImportContacts: onImportContacts,
    initialName: initialName as String?,
    onSaved: onSaved,
    onPersonCreated: onPersonCreated,
  );
}
