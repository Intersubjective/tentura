import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/statement/ui/widget/statement_composer_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../bloc/profile_statements_cubit.dart';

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
      onPressed: () => unawaited(_write(context, l10n)),
    );
  }

  Future<void> _write(BuildContext context, L10n l10n) async {
    // The profile may become unavailable, and this action with it, while the
    // composer is open. The confirmation must not depend on that.
    final messenger = ScaffoldMessenger.of(context);
    final list = context.read<ProfileStatementsCubit>();
    if (!await showStatementComposer(context, subject: subject)) return;
    if (subject != null) {
      showSnackBarOn(messenger, text: l10n.statementComposerSubmitted);
      return;
    }
    showSnackBarOn(messenger, text: l10n.statementComposerPublished);
    if (!list.isClosed) await list.fetch(showLoading: false);
  }
}
