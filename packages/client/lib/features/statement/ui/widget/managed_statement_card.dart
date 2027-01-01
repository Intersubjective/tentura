import 'dart:async';

import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../../domain/entity/statement.dart';
import 'statement_composer_sheet.dart';

typedef ManagedStatementAction = ({
  String label,
  Future<void> Function() onPressed,
});

/// One statement, or the request to write one, with what the account can do about it.
class ManagedStatementCard extends StatelessWidget {
  const ManagedStatementCard({
    required this.actions,
    required this.enabled,
    this.label,
    this.people = const [],
    this.person,
    this.personDetail,
    this.text,
    this.requestTitle,
    this.status,
    super.key,
  });

  factory ManagedStatementCard.written(
    BuildContext context, {
    required OwnStatement statement,
    required Profile subject,
    required bool enabled,
    bool onProfile = false,
    bool? published,
    List<ManagedStatementAction> actions = const [],
  }) {
    final l10n = L10n.of(context)!;
    return ManagedStatementCard(
      key: ValueKey(statement.statementId),
      person: onProfile ? l10n.statementsMine : subject.shownName,
      text: statement.text,
      requestTitle: statement.requestTitle,
      status: [
        switch (statement.decision) {
          StatementDecision.approved when published == false =>
            l10n.statementsNotOnProfile,
          StatementDecision.approved => l10n.statementsAccepted,
          StatementDecision.declined => l10n.statementsDeclined,
          _ =>
            statement.awaitsReview(DateTime.now())
                ? l10n.statementsSubmitted
                : l10n.statementsExpired,
        },
        if (statement.earlierPublishedRevisionId != null)
          l10n.statementsEarlierVersionPublished,
      ].join(' · '),
      enabled: enabled,
      actions: [
        (
          label: l10n.statementsEdit,
          onPressed: () => showStatementComposer(
            context,
            subject: subject,
            base: statement,
          ),
        ),
        ...actions,
      ],
    );
  }

  /// Why the card is here, above everything else.
  final String? label;

  /// Everybody the card is about, where there may be several.
  final List<Profile> people;

  /// Who wrote it, or whom it is about; absent on the account's own words
  /// about itself.
  final String? person;

  /// What [person] did.
  final String? personDetail;

  /// Null where the card must not quote it.
  final String? text;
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
          if (label case final label?)
            Text(label, style: TenturaText.meta(tt.textMuted)),
          if (people.isNotEmpty) TenturaAvatarStack(profiles: people),
          if (person case final person?)
            Text(person, style: TenturaText.titleSmall(tt.text)),
          if (personDetail case final detail?)
            Text(detail, style: TenturaText.meta(tt.textMuted)),
          if (text case final text?)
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
