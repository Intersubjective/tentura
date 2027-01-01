import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/features/contacts/ui/widget/contact_import_sheet.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';

import 'phantom_create_sheet.dart';

/// Shared by the rail and own profile, outside the People page's scope.
Future<void> showAccountAddPerson(BuildContext context, String accountId) =>
    showNonMapAddPerson(
      context,
      accountId: accountId,
      friendNames: () => GetIt.I<FriendsCubit>().state.friends.values.map(
        (friend) => friend.shownName,
      ),
    );

/// Opens the add-person flow from a page that doesn't supply a Field anchor.
/// [friendNames] is read when importing, so matching uses the current list.
Future<void> showNonMapAddPerson(
  BuildContext context, {
  required String accountId,
  required Iterable<String> Function() friendNames,
  String? initialName,
  Future<void> Function(String createdId)? onPersonCreated,
}) {
  Future<void> refresh() async => PhantomFieldAccess.enabled?.refresh();
  return showAddPerson(
    context,
    position: null,
    initialName: initialName,
    onPersonCreated: onPersonCreated,
    onSaved: refresh,
    onImportContacts: (context) => showContactImportSheet(
      context,
      accountId: accountId,
      activePersonIds: () => PhantomFieldAccess.enabled?.field?.phantoms.map(
        (person) => person.id,
      ),
      namesOnMap: () => [
        ...friendNames(),
        ...?PhantomFieldAccess.enabled?.field?.phantoms.map(
          (person) => person.displayName,
        ),
      ],
      onImported: refresh,
    ),
  );
}
