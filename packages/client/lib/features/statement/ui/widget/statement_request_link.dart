import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/statement.dart';

/// The Request that a statement in a sheet links to, under its heading.
///
/// Moved out of the statement sheet of a profile for the review of a
/// statement; it only puts a heading and [TenturaTextAction] together.
class StatementRequestLink extends StatelessWidget {
  const StatementRequestLink({
    required this.request,
    required this.onOpen,
    super.key,
  });

  final StatementRequest request;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: tt.rowGap,
      children: [
        Text(
          L10n.of(context)!.profileStatementRelatedRequests,
          style: TenturaText.titleSmall(tt.text),
        ),
        TenturaTextAction(
          label: request.title,
          icon: Icon(Icons.link, size: tt.iconSize),
          flushStart: true,
          inActionRow: true,
          onPressed: onOpen,
        ),
      ],
    );
  }
}
