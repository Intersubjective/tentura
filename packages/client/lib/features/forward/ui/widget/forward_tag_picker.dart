import 'package:flutter/material.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/people_tags/ui/widget/all_tags_view.dart';
import 'package:tentura/features/people_tags/ui/widget/people_tag_filter_options.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/forward_cubit.dart';

/// The graph composer's tags: a tap picks the tag's people, and the
/// individual-forward note and the outside-the-tag hint come with the chips.
/// The recipient list only narrows by tag and shows [ForwardTagCloud] alone.
class ForwardTagPicker extends StatelessWidget {
  const ForwardTagPicker({
    required this.state,
    required this.onToggle,
    required this.activeTagMembers,
    required this.onToggleTag,
    super.key,
  });

  final ForwardState state;

  /// Row toggle of the hint people.
  final ValueChanged<String> onToggle;

  /// Picked tag id → its members.
  final Map<String, Set<String>> activeTagMembers;

  final void Function(String tagId, Iterable<String> memberIds) onToggleTag;

  @override
  Widget build(BuildContext context) {
    final active = activeTagMembers.keys.toSet();
    return PeopleTagFilterOptions(
      activeIds: active,
      onToggle: onToggleTag,
      builder: (context, options, toggle) {
        if (options.isEmpty) return const SizedBox.shrink();
        final tt = context.tt;
        final l10n = L10n.of(context)!;
        final outside = active.isEmpty
            ? const <ForwardCandidate>[]
            : state.outsideTagSuggestions({
                for (final ids in activeTagMembers.values) ...ids,
              });
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tt.screenHPadding,
            vertical: tt.rowGap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ForwardTagCloud(
                options: options,
                activeIds: active,
                onToggle: toggle,
              ),
              SizedBox(height: tt.rowGap),
              Text(
                l10n.peopleTagsForwardNote,
                key: const ValueKey('forward-tag-note'),
                style: TenturaText.bodySmall(tt.textMuted),
              ),
              if (outside.isNotEmpty) ...[
                SizedBox(height: tt.rowGap),
                Text(
                  l10n.peopleTagsForwardOutsideTag,
                  key: const ValueKey('forward-tag-outside-hint'),
                  style: TenturaText.labelSmall(tt.textMuted),
                ),
                for (final c in outside)
                  InkWell(
                    key: ValueKey('forward-tag-outside-${c.id}'),
                    onTap: () => onToggle(c.id),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: tt.rowGap),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              c.profile.shownName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TenturaText.body(tt.text),
                            ),
                          ),
                          if (state.selectedIds.contains(c.id))
                            Icon(
                              Icons.check,
                              size: tt.iconSize,
                              color: tt.info,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// «Tags» on a narrow or a low window, where a cloud of chips leaves no room
/// for people: opens [showForwardTagsDialog] and says how many tags are on.
class ForwardTagsButton extends StatelessWidget {
  const ForwardTagsButton({
    required this.activeCount,
    required this.onPressed,
    super.key,
  });

  static const buttonKey = Key('ForwardTagsButton');

  final int activeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return activeCount == 0
        ? OutlinedButton(
            key: buttonKey,
            onPressed: onPressed,
            child: Text(l10n.peopleTagsFilterButton),
          )
        : FilledButton(
            key: buttonKey,
            onPressed: onPressed,
            child: Text(l10n.peopleTagsFilterButtonActive(activeCount)),
          );
  }
}

abstract final class ForwardTagsDialogKeys {
  static const clearAll = Key('ForwardTagsDialog.clearAll');
  static const selectAll = Key('ForwardTagsDialog.selectAll');
  static const done = Key('ForwardTagsDialog.done');
}

/// All tags over the whole screen of a phone or a low window, in a dialog
/// elsewhere. Each tap narrows the recipient list of
/// [cubit] at once; «Done», the cross and Back only close it. [onToggle] is
/// the page's own, so a tag still being read is applied after closing too.
Future<void> showForwardTagsDialog(
  BuildContext context, {
  required ForwardCubit cubit,
  required ValueChanged<PeopleTagFilterOption> onToggle,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) {
    // A scaffold of its own shows a failed read's snack bar over the tags.
    final tags = Scaffold(
      body: SafeArea(
        child: BlocSelector<ForwardCubit, ForwardState, Set<String>>(
          bloc: cubit,
          selector: (state) => state.tagFilter.keys.toSet(),
          builder: (_, active) => PeopleTagFilterOptions(
            activeIds: active,
            onToggle: cubit.toggleTagFilter,
            builder: (_, options, _) {
              final off = [
                for (final option in options)
                  if (!active.contains(option.id)) option,
              ];
              return AllTagsView(
                clearAllKey: ForwardTagsDialogKeys.clearAll,
                selectAllKey: ForwardTagsDialogKeys.selectAll,
                doneKey: ForwardTagsDialogKeys.done,
                onClearAll: active.isEmpty ? null : cubit.clearTagFilter,
                onSelectAll: off.isEmpty ? null : () => off.forEach(onToggle),
                onDone: () => Navigator.of(dialogContext).pop(),
                chips: ForwardTagCloud(
                  options: options,
                  activeIds: active,
                  onToggle: onToggle,
                  showCounts: true,
                ),
              );
            },
          ),
        ),
      ),
    );
    if (dialogContext.windowClass == WindowClass.compact ||
        dialogContext.shortViewportHeight) {
      return Dialog.fullscreen(child: tags);
    }
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: TenturaSpacing.dialogMaxWidth,
          maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.8,
        ),
        child: tags,
      ),
    );
  },
);

/// Tag chips that can be switched on and off, wrapped over several lines.
class ForwardTagCloud extends StatelessWidget {
  const ForwardTagCloud({
    required this.options,
    required this.activeIds,
    required this.onToggle,
    this.showCounts = false,
    super.key,
  });

  final List<PeopleTagFilterOption> options;
  final Set<String> activeIds;
  final ValueChanged<PeopleTagFilterOption> onToggle;

  /// How many people each tag has, after its name.
  final bool showCounts;

  @override
  Widget build(BuildContext context) => showCounts
      ? LayoutBuilder(
          builder: (context, constraints) =>
              _cloud(context, maxWidth: constraints.maxWidth),
        )
      : _cloud(context);

  Widget _chip(
    BuildContext context,
    PeopleTagFilterOption option, {
    double? maxWidth,
  }) {
    final selected = activeIds.contains(option.id);
    if (maxWidth == null) {
      return PeopleTagFilterChip(
        option: option,
        selected: selected,
        steadyWidth: true,
      );
    }
    final tt = context.tt;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          // Reads as «name, count», without the glyph.
          child: Semantics(
            label: option.name,
            excludeSemantics: true,
            child: PeopleTagFilterChip(
              option: option,
              selected: selected,
              steadyWidth: true,
              // Leaves room for the count.
              maxWidth: maxWidth - kMinInteractiveDimension,
            ),
          ),
        ),
        SizedBox(width: tt.iconTextGap),
        Text(
          '${option.count}',
          style: TenturaText.bodySmall(tt.textMuted),
        ),
      ],
    );
  }

  Widget _cloud(BuildContext context, {double? maxWidth}) {
    final tt = context.tt;
    return Wrap(
      // The rows' tap targets already leave room between the chips.
      spacing: tt.rowGap,
      children: [
        for (final option in options)
          Semantics(
            button: true,
            selected: activeIds.contains(option.id),
            child: InkWell(
              key: ValueKey('forward-tag-chip-${option.id}'),
              onTap: () => onToggle(option),
              borderRadius: BorderRadius.circular(TenturaRadii.tag),
              child: ConstrainedBox(
                constraints: TenturaSpacing.interactiveMinConstraints,
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: _chip(context, option, maxWidth: maxWidth),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
