import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/string_input_validator.dart';

/// Renames a contact as the viewer sees them.
final class RenameContactDialog with StringInputValidator {
  const RenameContactDialog._();

  /// Returns true when the contact map changed (renamed or reset).
  static Future<bool?> show(BuildContext context, {required Profile profile}) {
    final l10n =
        L10n.of(context) ?? lookupL10n(Localizations.localeOf(context));
    final hasContactName = profile.contactName.isNotEmpty;
    final original = l10n.renameContactOriginalName(profile.displayName);
    return TenturaTextPromptDialog.show<bool>(
      context: context,
      title: l10n.renameContactTitle,
      introLines: [
        if (profile.handle.isEmpty)
          original
        else
          '$original @${profile.handle}',
      ],
      fieldLabel: l10n.renameContactFieldLabel,
      helper: l10n.renameContactHelper,
      initialValue: hasContactName ? profile.contactName : profile.displayName,
      maxLength: kTitleMaxLength,
      validator: (value) => const RenameContactDialog._().displayNameValidator(
        l10n,
        value?.trim(),
      ),
      confirmLabel: l10n.buttonSave,
      secondaryLabel: hasContactName ? l10n.renameContactReset : null,
      onSecondary: hasContactName
          ? () async {
              await GetIt.I<ContactsCase>().reset(subjectId: profile.id);
              return true;
            }
          : null,
      onSubmit: (value) async {
        await GetIt.I<ContactsCase>().rename(
          subjectId: profile.id,
          contactName: value.trim(),
        );
        return true;
      },
    );
  }
}
