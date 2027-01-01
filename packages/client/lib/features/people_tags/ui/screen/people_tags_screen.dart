import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tag_suggestion_case.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';
import 'package:tentura/ui/widget/undo_snack_bar.dart';

import '../widget/person_auto_tag_name.dart';
import '../widget/tag_editor_dialog.dart';

/// The viewer's own tags (reorder, delete with Undo) and the switches that
/// put the automatic tags into the Field filters.
@RoutePage()
class PeopleTagsScreen extends StatefulWidget {
  const PeopleTagsScreen({super.key});

  @override
  State<PeopleTagsScreen> createState() => _PeopleTagsScreenState();
}

class _PeopleTagsScreenState extends State<PeopleTagsScreen> {
  final _peopleTags = GetIt.I<PeopleTagsCase>();

  late final StreamSubscription<void> _reconnects;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _reconnects = _peopleTags.reconnects.listen((_) => _retry());
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_reconnects.cancel());
    super.dispose();
  }

  void _retry() {
    if (_loadError == null) return;
    setState(() => _loadError = null);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _peopleTags.ensureLoaded();
    } catch (error, stack) {
      _peopleTags.logger.warning('people tags load failed', error, stack);
      if (mounted) setState(() => _loadError = error);
      return;
    }
    await _run(() async {
      await _peopleTags.loadAutoTags();
      await _peopleTags.loadSuggestionState();
    });
  }

  void _addTag() => unawaited(
    showTagEditorDialog(
      context,
      onSave: (name, glyph, color) =>
          _peopleTags.createTag(name: name, glyph: glyph, color: color),
    ),
  );

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e, s) {
      if (mounted) {
        showSnackBar(
          context,
          isError: true,
          text: e.toString(),
          error: e,
          stackTrace: s,
        );
      }
    }
  }

  Future<void> _setSuggestions({required bool on}) => _run(() async {
    final suggestions = GetIt.I<PeopleTagSuggestionCase>();
    await (on ? suggestions.enable() : suggestions.disable());
    await _peopleTags.loadSuggestionState();
  });

  Future<void> _delete(PersonTag tag) => _run(() async {
    final l10n = L10n.of(context)!;
    final confirmed = await TenturaConfirmDialog.show(
      context: context,
      title: l10n.peopleTagsDelete,
      content: l10n.peopleTagsDeleteConfirm(tag.count),
      cancelLabel: l10n.buttonCancel,
      confirmLabel: l10n.buttonDelete,
      destructive: true,
    );
    if (!mounted || confirmed != true) return;
    final snapshot = await _peopleTags.deleteTag(tag.id);
    if (!mounted) return;
    showUndoSnackBar(
      context,
      text: L10n.of(context)!.peopleTagsDeleted,
      onUndo: () => unawaited(_run(() => _peopleTags.restoreTag(snapshot))),
    );
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return HomeRailFrame(
      selectedTab: HomeTab.me,
      child: Scaffold(
        appBar: TenturaTopBar.of(
          context,
          leading: const AutoLeadingWithFallback(fallbackPath: kPathPeople),
          title: Text(l10n.peopleTagsScreenTitle),
        ),
        body: SafeArea(
          child: TenturaContentColumn(
            child: StreamBuilder<void>(
              stream: _peopleTags.changes,
              builder: (context, _) {
                if (!_peopleTags.hasLoaded) {
                  final error = _loadError;
                  return error == null
                      ? const Center(child: TenturaCircularProgress())
                      : ScreenLoadErrorPanel(
                          details: describeScreenLoadError(
                            error: error,
                            l10n: l10n,
                          ),
                          onRetry: _retry,
                        );
                }
                final tags = _peopleTags.tags;
                final auto = _peopleTags.autoTags;
                return ListView(
                  padding: EdgeInsets.all(tt.screenHPadding),
                  children: [
                    TenturaSectionHeader(
                      spacing: SectionSpacing.flushTop,
                      label: l10n.peopleTagsYourTags,
                    ),
                    if (tags.isEmpty)
                      TenturaEmptyState(
                        icon: Icons.sell_outlined,
                        title: l10n.peopleTagsEmpty,
                        actionLabel: l10n.peopleTagsNewTag,
                        onAction: _addTag,
                        inline: true,
                      ),
                    if (tags.isNotEmpty)
                      TenturaMenuGroup(
                        children: [
                          for (var i = 0; i < tags.length; i++)
                            _TagRow(
                              tag: tags[i],
                              canMoveUp: i > 0,
                              canMoveDown: i < tags.length - 1,
                              onMove: (ord) => unawaited(
                                _run(
                                  () => _peopleTags.moveTag(
                                    id: tags[i].id,
                                    ord: ord,
                                  ),
                                ),
                              ),
                              onDelete: () => unawaited(_delete(tags[i])),
                              position: i + 1,
                            ),
                        ],
                      ),
                    if (auto.isNotEmpty) ...[
                      TenturaMenuGroup.section(
                        title: l10n.peopleTagsAutomatic,
                        leadingIcons: false,
                        children: [
                          for (final a in auto)
                            ListTile(
                              onTap: () => unawaited(
                                context.router.push(
                                  PeopleAutoTagRoute(kind: a.kind),
                                ),
                              ),
                              title: Text(personAutoTagName(l10n, a.kind)),
                              subtitle: ExcludeSemantics(
                                child: Text(l10n.peopleTagsShowInFilters),
                              ),
                              // The count sits on the same side as in the own tags.
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: tt.iconTextGap,
                                children: [
                                  Text('${a.count}'),
                                  Semantics(
                                    container: true,
                                    label:
                                        '${personAutoTagName(l10n, a.kind)}, '
                                        '${l10n.peopleTagsShowInFilters}',
                                    child: Switch(
                                      key: Key(
                                        'people-tags-auto-switch-${a.kind}',
                                      ),
                                      value: a.showInFilters,
                                      onChanged: (v) => unawaited(
                                        _run(
                                          () => _peopleTags
                                              .setAutoTagShownInFilters(
                                                kind: a.kind,
                                                show: v,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    SizedBox(height: tt.sectionGap),
                    TenturaMenuGroup(
                      children: [
                        MergeSemantics(
                          child: ListTile(
                            title: Text(l10n.peopleTagsSuggestEnable),
                            // Until the server state is known, a spinner instead of
                            // a switch that would show a wrong OFF (#699).
                            trailing: _peopleTags.suggestionsLoaded
                                ? Switch(
                                    key: const Key(
                                      'people-tags-suggestions-switch',
                                    ),
                                    value: _peopleTags.suggestionsEnabled,
                                    onChanged: (v) =>
                                        unawaited(_setSuggestions(on: v)),
                                  )
                                : const SizedBox.square(
                                    key: Key('people-tags-suggestions-loading'),
                                    dimension: 18,
                                    child: TenturaCircularProgress(
                                      strokeWidth: 2,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.tag,
    required this.position,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMove,
    required this.onDelete,
  });

  final PersonTag tag;

  /// 1-based place of the tag in the list.
  final int position;
  final bool canMoveUp;
  final bool canMoveDown;
  final ValueChanged<int> onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    return ListTile(
      onTap: () =>
          unawaited(context.router.push(PeopleTagRoute(tagId: tag.id))),
      leading: TagGlyph(glyph: tag.glyph, colorIndex: tag.color),
      title: Text(tag.name),
      subtitle: tag.countOffField > 0
          ? Text(l10n.peopleTagsOffField(tag.countOffField))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${tag.count}'),
          Builder(
            builder: (anchor) => IconButton(
              key: Key('people-tags-row-menu-${tag.id}'),
              icon: const Icon(Icons.more_vert),
              tooltip: MaterialLocalizations.of(context).showMenuTooltip,
              onPressed: () => unawaited(
                showAnchoredPopupMenu<void>(
                  anchorContext: anchor,
                  sheetTitle: tag.name,
                  items: [
                    if (canMoveUp)
                      PopupMenuItem<void>(
                        key: Key('people-tags-move-up-${tag.id}'),
                        onTap: () => onMove(position - 1),
                        child: TenturaMenuItemLabel(
                          icon: Icons.arrow_upward,
                          label: l10n.peopleTagsMoveUp,
                        ),
                      ),
                    if (canMoveDown)
                      PopupMenuItem<void>(
                        key: Key('people-tags-move-down-${tag.id}'),
                        onTap: () => onMove(position + 1),
                        child: TenturaMenuItemLabel(
                          icon: Icons.arrow_downward,
                          label: l10n.peopleTagsMoveDown,
                        ),
                      ),
                    if (canMoveUp || canMoveDown) const PopupMenuDivider(),
                    PopupMenuItem<void>(
                      key: Key('people-tags-delete-${tag.id}'),
                      onTap: onDelete,
                      child: TenturaMenuItemLabel(
                        icon: Icons.delete_outline,
                        label: l10n.peopleTagsDelete,
                        destructive: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
