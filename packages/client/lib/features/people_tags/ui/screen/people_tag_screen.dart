import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/di/phantom_actions.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_sheet.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_field_builder.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/widget/auto_leading_with_fallback.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../widget/add_people_sheet.dart';
import '../widget/people_tag_person_row.dart';
import '../widget/people_tag_profiles.dart';
import '../widget/people_tags_inherited.dart';
import '../widget/tag_editor_dialog.dart';

/// One own tag: its people with ×, the editor, and Add people.
@RoutePage()
class PeopleTagScreen extends StatefulWidget {
  const PeopleTagScreen({
    @PathParam('tagId') this.tagId = '',
    super.key,
  });

  final String tagId;

  @override
  State<PeopleTagScreen> createState() => _PeopleTagScreenState();
}

class _PeopleTagScreenState extends State<PeopleTagScreen> {
  final _peopleTags = GetIt.I<PeopleTagsCase>();
  final _profiles = PeopleTagProfiles();

  late final StreamSubscription<void> _subscription;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _subscription = _peopleTags.changes.listen((_) => _loadProfiles());
    unawaited(_load());
    _loadProfiles();
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _peopleTags.load();
    } catch (error, stack) {
      _peopleTags.logger.warning('people tag load failed', error, stack);
      if (!mounted) return;
      if (_peopleTags.hasLoaded) {
        showSnackBar(
          context,
          isError: true,
          text: error.toString(),
          error: error,
          stackTrace: stack,
        );
      } else {
        setState(() => _loadError = error);
      }
    }
  }

  void _retry() {
    setState(() => _loadError = null);
    unawaited(_load());
  }

  void _addPeople() => unawaited(
    _run(() => showAddPeopleSheet(context, tagId: widget.tagId)),
  );

  /// Shown while there is no tag to list: loading, a failed load, or a tag
  /// that no longer exists.
  Widget _withoutTag(L10n l10n) {
    if (_loadError case final error?) {
      return ScreenLoadErrorPanel(
        details: describeScreenLoadError(error: error, l10n: l10n),
        onRetry: _retry,
      );
    }
    if (!_peopleTags.hasLoaded) {
      return const Center(child: TenturaCircularProgress());
    }
    return TenturaEmptyState(
      icon: Icons.label_off_outlined,
      title: l10n.peopleTagNotFoundTitle,
      body: l10n.peopleTagNotFoundBody,
      actionLabel: l10n.peopleTagsScreenTitle,
      onAction: () =>
          unawaited(context.router.replace(const PeopleTagsRoute())),
    );
  }

  void _loadProfiles() => unawaited(
    _run(() async {
      final people = _accountMemberIds;
      final inviterIds = {
        for (final id in people) _peopleTags.inheritedFrom(widget.tagId, id),
      }.whereType<String>();
      final arrived = await _profiles.ensure({...people, ...inviterIds});
      if (arrived && mounted) setState(() {});
    }),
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

  PersonTag? get _tag {
    for (final t in _peopleTags.tags) {
      if (t.id == widget.tagId) return t;
    }
    return null;
  }

  Future<void> _edit(PersonTag tag) => showTagEditorDialog(
    context,
    initial: tag,
    onSave: (name, glyph, color) => _peopleTags.updateTag(
      id: tag.id,
      name: name,
      glyph: glyph,
      color: color,
    ),
  );

  // The membership wire index contains both account IDs and private person
  // IDs. Only account IDs go through the public profile lookup.
  Iterable<String> get _accountMemberIds =>
      _peopleTags.peopleInTag(widget.tagId).where(_isAccount);

  bool _isAccount(String id) => !id.startsWith('PH');

  @override
  Widget build(BuildContext context) => PhantomFieldBuilder(
    builder: (context, field) =>
        _buildMembers(context, field?.phantoms ?? const []),
  );

  Widget _buildMembers(BuildContext context, List<Phantom> fieldPeople) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    return StreamBuilder<void>(
      stream: _peopleTags.changes,
      builder: (context, _) {
        final tag = _tag;
        final people = _accountMemberIds.toList()
          ..sort((a, b) => _label(a).compareTo(_label(b)));
        final phantoms = [
          for (final person in fieldPeople)
            if (person.ownTagIds.contains(widget.tagId)) person,
        ];
        return HomeRailFrame(
          selectedTab: HomeTab.me,
          child: Scaffold(
            appBar: TenturaTopBar.of(
              context,
              leading: const AutoLeadingWithFallback(
                fallbackPath: kPathPeopleTags,
              ),
              title: Text(tag?.name ?? ''),
              actions: [
                if (tag != null)
                  IconButton(
                    key: const Key('people-tag-edit'),
                    tooltip: l10n.peopleTagsEditTitle,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => unawaited(_edit(tag)),
                  ),
              ],
            ),
            body: SafeArea(
              child: TenturaContentColumn(
                child: tag == null
                    ? _withoutTag(l10n)
                    : ListView(
                        padding: EdgeInsets.all(tt.screenHPadding),
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            runSpacing: tt.rowGap,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TagGlyph(
                                    glyph: tag.glyph,
                                    colorIndex: tag.color,
                                  ),
                                  SizedBox(width: tt.rowGap),
                                  Text(
                                    '${people.length + phantoms.length}',
                                    key: const Key('people-tag-count'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ],
                              ),
                              FilledButton.tonal(
                                key: const Key('people-tag-add-people'),
                                onPressed: _addPeople,
                                child: Text(l10n.peopleTagsAddPeople),
                              ),
                            ],
                          ),
                          SizedBox(height: tt.rowGap),
                          if (people.isEmpty && phantoms.isEmpty)
                            TenturaEmptyState(
                              inline: true,
                              icon: Icons.people_outline,
                              title: l10n.peopleTagEmptyTitle,
                              body: l10n.peopleTagEmptyBody,
                            )
                          else
                            TenturaMenuGroup(
                              children: [
                                for (final id in people)
                                  PeopleTagPersonRow(
                                    id: id,
                                    profile: _profiles.of(id),
                                    showInheritedMarker: _peopleTags
                                        .isInheritedMember(
                                          widget.tagId,
                                          id,
                                        ),
                                    inheritedSemanticsLabel:
                                        _peopleTags.isInheritedMember(
                                          widget.tagId,
                                          id,
                                        )
                                        ? peopleTagsInheritedSemantics(
                                            l10n,
                                            _peopleTags,
                                            _profiles,
                                            widget.tagId,
                                            id,
                                          )
                                        : null,
                                    trailing: _removeButton(
                                      l10n,
                                      id,
                                      _label(id),
                                    ),
                                  ),
                                for (final person in phantoms)
                                  TenturaListRow(
                                    key: Key('people-tag-person-${person.id}'),
                                    inset: TenturaListRowInset.card,
                                    verticalPadding: tt.iconTextGap,
                                    leading: PrivatePersonAvatar.phantom(
                                      objectKey: person.privateAvatarObjectKey,
                                      size: tt.avatarSize,
                                      displayName: person.displayName,
                                      emoji: person.emoji,
                                    ),
                                    title: Text(
                                      person.displayName,
                                      style: TenturaText.titleSmall(tt.text),
                                    ),
                                    subtitle: Text(
                                      l10n.constellationPhantomStatus,
                                      style: TenturaText.meta(tt.textMuted),
                                    ),
                                    onTap: () => unawaited(
                                      showPhantomContextSheet(
                                        context,
                                        id: person.id,
                                        displayName: person.displayName,
                                      ),
                                    ),
                                    trailing: _removeButton(
                                      l10n,
                                      person.id,
                                      person.displayName,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _removeButton(L10n l10n, String id, String label) => IconButton(
    key: Key('people-tag-person-remove-$id'),
    tooltip: l10n.peopleTagsRemovePerson(label),
    icon: const Icon(Icons.close),
    onPressed: () => unawaited(
      _run(() async {
        await _peopleTags.removeFromTag(personId: id, tagId: widget.tagId);
        if (!_isAccount(id)) await PhantomFieldAccess.enabled?.refresh();
      }),
    ),
  );

  String _label(String id) => _profiles.of(id)?.shownName ?? id;
}
