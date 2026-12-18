import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/intl.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/capability/tag_evidence.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../domain/use_case/profile_view_case.dart';

/// The drill-down content lives in the same sheet as the tier explanation.
Widget profileHelpEvidence({
  required CapabilityTag tag,
  required Future<ProfileTagEvidencePage> Function(String? cursor) fetch,
}) {
  List<ProfileTagEvidence>? events;
  String? nextCursor;
  var loading = false;
  var failed = false;
  return StatefulBuilder(
    builder: (context, update) {
      final l10n = L10n.of(context);
      if (l10n == null) return const SizedBox.shrink();
      final tt = context.tt;
      final current = events;

      Future<void> load() async {
        if (loading) return;
        update(() {
          loading = true;
          failed = false;
        });
        try {
          final page = await fetch(nextCursor);
          if (!context.mounted) return;
          update(() {
            events = [...?events, ...page.events];
            nextCursor = page.nextCursor;
            loading = false;
          });
        } on Object {
          if (!context.mounted) return;
          update(() {
            loading = false;
            failed = true;
          });
        }
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: tt.rowGap),
          if (current != null) ...[
            if (current.isEmpty)
              TenturaEmptyState(
                icon: Icons.fact_check_outlined,
                title: l10n.profileHelpEvidenceEmpty,
                inline: true,
              ),
            for (final item in current) _evidenceRow(context, l10n, tag, item),
          ],
          if (failed) TenturaNotice(message: l10n.errorGenericAction),
          if (loading)
            const Center(child: TenturaCircularProgress())
          else if (current == null || nextCursor != null)
            TenturaTextAction(
              label: current == null
                  ? l10n.profileHelpEvidenceDetails
                  : l10n.beaconChildRequestsLoadMore,
              onPressed: () => unawaited(load()),
              flushStart: true,
            ),
        ],
      );
    },
  );
}

Widget _evidenceRow(
  BuildContext context,
  L10n l10n,
  CapabilityTag tag,
  ProfileTagEvidence item,
) {
  final (:actor, :event) = item;
  final beaconTitle = switch (event.beacon) {
    VisibleEvidenceBeacon(:final title) => title,
    HiddenEvidenceBeacon() => l10n.profileHelpEvidenceHiddenRequest,
    null => null,
  };
  final description = switch (event.kind) {
    TagEvidenceKind.outcomeConfirmation =>
      beaconTitle == null
          ? l10n.profileHelpEvidenceOutcomeWithoutRequest
          : l10n.profileHelpEvidenceOutcome(beaconTitle),
    TagEvidenceKind.forward => l10n.profileHelpEvidenceForward(
      tag.labelOf(l10n),
    ),
    TagEvidenceKind.seed => l10n.profileHelpEvidenceSeed,
  };
  // The endpoint returns a UTC calendar day, not the viewer's local instant.
  final date = DateFormat(
    l10n.localeName.startsWith('ru') ? 'dd.MM.yyyy' : 'd MMM yyyy',
    l10n.localeName,
  ).format(event.occurredAt);
  final tt = context.tt;
  return TenturaListRow(
    inset: TenturaListRowInset.none,
    leading: actor == null ? null : SelfAwareAvatar.small(profile: actor),
    title: Text(actor?.shownName ?? l10n.profileHelpEvidenceHiddenActor),
    subtitle: Text(description, style: TenturaText.bodyMedium(tt.text)),
    supporting: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (beaconTitle != null &&
            event.kind != TagEvidenceKind.outcomeConfirmation)
          Text(beaconTitle, style: TenturaText.bodyMedium(tt.textMuted)),
        Text(date, style: TenturaText.bodyMedium(tt.textMuted)),
      ],
    ),
    onTap: actor == null
        ? null
        : () => unawaited(GetIt.I<AppNavigator>().openProfile(actor.id)),
  );
}
