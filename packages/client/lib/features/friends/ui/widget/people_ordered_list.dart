import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/people_list_order.dart';
import 'package:tentura/features/friends/ui/people_new_subtitle.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/relative_time.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

/// Trusted-people rows in #912 order: optional «New» section, then by activity.
class PeopleOrderedList extends StatelessWidget {
  const PeopleOrderedList({
    required this.friends,
    required this.friendContexts,
    required this.listMeta,
    this.optimisticListMeta = const {},
    super.key,
  });

  final Map<String, Profile> friends;
  final Map<String, FriendContext> friendContexts;
  final Map<String, PersonListMeta> listMeta;
  final Map<String, PersonListMeta> optimisticListMeta;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: GetIt.I.isRegistered<StatementSessionCase>()
        ? GetIt.I<StatementSessionCase>().written
        : null,
    builder: (context, snapshot) => _list(snapshot.data ?? const []),
  );

  Widget _list(List<OwnStatement> written) {
    final sections = buildPeopleListSections(
      friends: friends,
      listMeta: listMeta,
      optimisticNew: optimisticListMeta,
    );
    final mergedMeta = <String, PersonListMeta>{
      ...listMeta,
      for (final e in optimisticListMeta.entries)
        e.key: listMeta[e.key]?.mergedWith(e.value) ?? e.value,
    };

    return RelativeTimestampTicker(
      builder: (context) {
        final now = RelativeTimestampTicker.now();
        final l10n = L10n.of(context)!;

        final pending = {
          for (final row in written)
            if (row.awaitsReview(now)) row.subjectId,
        };
        Widget personTile(Profile profile, {required bool inNewSection}) {
          final meta = mergedMeta[profile.id];
          String? trustOverride;
          String? interactionSuffix;
          if (inNewSection &&
              meta?.newSince != null &&
              meta!.newReason != null) {
            trustOverride = peopleNewSectionSubtitle(
              l10n: l10n,
              reason: meta.newReason!,
              newSince: meta.newSince!,
              now: now,
            );
          } else if (!inNewSection && meta?.lastInteractionAt != null) {
            interactionSuffix = compactRelativeTimeAgo(
              when: meta!.lastInteractionAt!,
              now: now,
              l10n: l10n,
            );
          }
          return NetworkPersonCard(
            key: ValueKey('people:${profile.id}:$inNewSection'),
            profile: profile,
            trailing: pending.contains(profile.id)
                ? Tooltip(
                    message: l10n.statementsWaitingHint,
                    child: const Icon(Icons.pending_actions_outlined),
                  )
                : null,
            friendContext: friendContexts[profile.id] ?? FriendContext.empty,
            trustLineOverride: trustOverride,
            interactionTimeSuffix: interactionSuffix,
          );
        }

        Iterable<Widget> personSection(
          String label,
          List<Profile> people, {
          required bool inNewSection,
        }) sync* {
          if (people.isEmpty) return;
          yield TenturaSectionHeader(
            spacing: SectionSpacing.separated,
            label: label,
            count: people.length,
          );
          yield TenturaTechCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < people.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  personTile(people[i], inNewSection: inNewSection),
                ],
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...personSection(
              l10n.friendsPeopleSectionNew,
              sections.newPeople,
              inNewSection: true,
            ),
            ...personSection(
              l10n.friendsPeopleSectionTrusted,
              sections.rest,
              inNewSection: false,
            ),
          ],
        );
      },
    );
  }
}
