import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_outcome.dart';
import 'package:tentura/features/closure/domain/entity/confirmation_attribution.dart';
import 'package:tentura/features/closure/domain/closure_exception.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tag_suggestion_event.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/tag_suggestion_card.dart';
import 'package:tentura_root/domain/entity/localizable.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/help_tag_visibility_notice.dart';

import '../bloc/closure_author_cubit.dart';
import '../widget/closure_footer.dart';
import '../widget/closure_member_row.dart';
import '../widget/closure_preview.dart';
import '../widget/closure_split_section.dart';
import '../widget/closure_story_field.dart';

/// Body of the author's «Подвести итоги» screen — extracted for widget tests
/// (no AutoRouter). Needs a [ClosureAuthorCubit] above it.
class ClosureAuthorView extends StatelessWidget {
  const ClosureAuthorView({
    this.peopleTagsEnabled = kPeopleTagsEnabled,
    super.key,
  });

  /// Offers the private "Tag them?" card; off with the gate.
  final bool peopleTagsEnabled;

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<ClosureAuthorCubit, ClosureAuthorState>(
        listenWhen: (p, c) => p.noticeTick != c.noticeTick,
        listener: (context, state) {
          final e = state.notice;
          if (e is ClosureStaleEpochException) {
            showSnackBar(context, text: L10n.of(context)!.closureAuthorStale);
          } else if (e != null) {
            showSnackBar(
              context,
              text: e is LocalizableException
                  ? (L10n.of(context)!.localeName == 'ru' ? e.toRu : e.toEn)
                  : e.toString(),
              isError: true,
              error: e,
            );
          }
        },
        builder: (context, state) {
          if (state.data == null) {
            return Center(
              child: state.loadError == null
                  ? const TenturaCircularProgress(adaptive: true)
                  : IconButton(
                      onPressed: context.read<ClosureAuthorCubit>().fetch,
                      icon: const Icon(Icons.refresh),
                    ),
            );
          }
          return _Body(state: state, peopleTagsEnabled: peopleTagsEnabled);
        },
      );
}

class _Body extends StatelessWidget {
  const _Body({required this.state, required this.peopleTagsEnabled});

  final ClosureAuthorState state;
  final bool peopleTagsEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final theme = Theme.of(context);
    final cubit = context.read<ClosureAuthorCubit>();
    final data = state.data!;
    // Active members first, leavers after, original order kept in each group.
    final members = <ClosureMember>[
      ...data.members.where((m) => m.departure == null),
      ...data.members.where((m) => m.departure != null),
    ];
    const gap = SizedBox(height: TenturaSpacing.section);
    // This screen is the author's own, so viewer and author are one person.
    final tagCandidates = peopleTagsEnabled
        ? PeopleTagSuggestionPlacements.closureCandidates(
            viewerId: '',
            authorId: '',
            memberIds: [for (final m in members) m.id],
            taggedIds: GetIt.I<PeopleTagsCase>().taggedIds,
          )
        : const <String>[];
    final tt = context.tt;
    // The standard page: a centred column of card sections with the screen
    // padding, not a full-width list of loose text (#733).
    return TenturaContentColumn(
      child: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: tt.screenHPadding,
          vertical: tt.sectionGap,
        ),
        children: [
          TenturaTechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.closureAuthorOutcomeHint,
                  style: theme.textTheme.bodySmall,
                ),
                if (data.members.length == 2) ...[
                  const SizedBox(height: TenturaSpacing.row),
                  Text(
                    l10n.closureAuthorTwoMembers,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (members.isNotEmpty) ...[
                  SizedBox(height: tt.rowGap),
                  helpTagVisibilityNotice(
                    context,
                    message: switch (state.attribution) {
                      ConfirmationAttribution.named =>
                        l10n.helpTagVisibilityConfirmation,
                      ConfirmationAttribution.anonymous =>
                        l10n.helpTagVisibilityConfirmationAnonymous,
                    },
                  ),
                ],
                if (members.any(
                  (m) => data.outcomes?[m.id] == ClosureOutcome.done,
                )) ...[
                  SizedBox(height: tt.rowGap),
                  Row(
                    spacing: tt.tightGap,
                    children: [
                      for (final (choice, label) in [
                        (
                          ConfirmationAttribution.named,
                          l10n.closureAttributionShowName,
                        ),
                        (
                          ConfirmationAttribution.anonymous,
                          l10n.closureAttributionAnonymous,
                        ),
                      ])
                        Expanded(
                          child: TenturaListRow(
                            inset: TenturaListRowInset.none,
                            selected: state.attribution == choice,
                            title: Text(label),
                            onTap: () => cubit.setAttribution(choice),
                          ),
                        ),
                    ],
                  ),
                ],
                for (final (i, m) in members.indexed)
                  ClosureMemberRow(
                    autofocus: i == 0,
                    key: ValueKey('closure.author.member.${m.id}'),
                    member: m,
                    outcome: data.outcomes?[m.id],
                    marked: data.myMarks.contains(m.id),
                    onOutcome: (o) => cubit.setOutcome(m.id, o),
                    onMark: (on) => cubit.setMark(m.id, on: on),
                  ),
              ],
            ),
          ),
          gap,
          TenturaTechCard(child: ClosureSplitSection(state: state)),
          gap,
          TenturaTechCard(
            child: ClosurePreview(data: data, beaconId: cubit.beaconId),
          ),
          gap,
          TenturaTechCard(
            child: ClosureStoryField(
              initial: data.story,
              onSave: cubit.saveStory,
            ),
          ),
          gap,
          if (tagCandidates.isNotEmpty) ...[
            TagSuggestionCard(
              event: PeopleTagSuggestionEvent.closure(cubit.beaconId),
              personIds: tagCandidates,
              names: members
                  .where((m) => tagCandidates.contains(m.id))
                  .map((m) => m.displayName ?? m.id)
                  .join(', '),
            ),
            gap,
          ],
          TenturaTechCard(child: ClosureFooter(state: state)),
        ],
      ),
    );
  }
}
