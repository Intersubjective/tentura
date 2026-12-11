import 'package:flutter/widgets.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/code_unit_length_formatter.dart';
import 'package:tentura/ui/util/string_input_validator.dart';

/// Asks for the issuer's private name for a new or pending invite.
final class InvitationAddresseeDialog with StringInputValidator {
  const InvitationAddresseeDialog._();

  /// Returns the trimmed addressee name, or null when cancelled.
  static Future<String?> show(
    BuildContext context, {
    String initialName = '',
    bool isEdit = false,
  }) {
    final l10n = L10n.of(context)!;
    return TenturaTextPromptDialog.show<String>(
      context: context,
      title: isEdit
          ? l10n.invitationAddresseeEditTitle
          : l10n.invitationAddresseeTitle,
      introLines: [
        if (!isEdit) ...[
          l10n.invitationDualPurposeBody,
          l10n.invitationSingleUseBody,
        ],
      ],
      fieldLabel: l10n.invitationAddresseeFieldLabel,
      helper: l10n.invitationAddresseeHelper,
      initialValue: CodeUnitLengthLimitingTextInputFormatter.truncate(
        initialName,
        kTitleMaxLength,
      ),
      maxLength: kTitleMaxLength,
      validator: (value) => const InvitationAddresseeDialog._()
          .inviteLabelValidator(l10n, value?.trim()),
      // Let the localized error wrap beside the counter (#1221).
      errorBuilder: (_, error) => Text(error),
      confirmLabel: isEdit ? l10n.buttonSave : l10n.buttonCreate,
      onSubmit: (value) async => value.trim(),
    );
  }
}
