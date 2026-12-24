import 'package:flutter/widgets.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

abstract final class ContextAddDialog {
  static Future<String?> show(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaTextPromptDialog.show<String>(
      context: context,
      title: l10n.addNewTopic,
      maxLength: kTitleMaxLength,
      confirmLabel: l10n.buttonOk,
      adaptive: true,
      submitOnDone: false,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      onSubmit: (value) async => value.trim(),
    );
  }
}
