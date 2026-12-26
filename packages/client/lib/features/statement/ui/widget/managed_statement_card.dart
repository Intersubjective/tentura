import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

typedef ManagedStatementAction = ({
  String label,
  Future<void> Function() onPressed,
});

/// One statement in full with what the account can do about it.
class ManagedStatementCard extends StatelessWidget {
  const ManagedStatementCard({
    required this.text,
    required this.actions,
    required this.enabled,
    this.person,
    this.requestTitle,
    this.status,
    super.key,
  });

  /// Who wrote it, or whom it is about; absent on the account's own words
  /// about itself.
  final String? person;
  final String text;
  final String? requestTitle;
  final String? status;
  final List<ManagedStatementAction> actions;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return TenturaTechCardStatic(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: tt.tightGap,
        children: [
          if (person case final person?)
            Text(person, style: TenturaText.titleSmall(tt.text)),
          Text(text, style: TenturaText.body(tt.text)),
          for (final line in [?requestTitle, ?status])
            Text(line, style: TenturaText.meta(tt.textMuted)),
          Wrap(
            spacing: tt.rowGap,
            children: [
              for (final (:label, :onPressed) in actions)
                TenturaTextAction(
                  label: label,
                  flushStart: true,
                  inActionRow: true,
                  onPressed: enabled ? () => unawaited(onPressed()) : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
