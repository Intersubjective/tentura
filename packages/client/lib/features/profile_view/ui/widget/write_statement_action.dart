import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/statement/ui/widget/statement_composer_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Opens the statement composer from a profile, a [TenturaTextAction].
class WriteStatementAction extends StatelessWidget {
  const WriteStatementAction({this.subject, super.key});

  /// Null for the viewer's own profile.
  final Profile? subject;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return TenturaTextAction(
      label: switch (subject) {
        final subject? => l10n.profileStatementWriteAbout(subject.shownName),
        null => l10n.profileStatementAdd,
      },
      flushStart: true,
      inActionRow: true,
      onPressed: () =>
          unawaited(showStatementComposer(context, subject: subject)),
    );
  }
}
