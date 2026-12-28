import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';
import 'package:tentura/ui/test_ids.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../../domain/constellation_people.dart';
import '../../domain/constellation_post_fade.dart';
import '../../domain/entity/constellation_field.dart';
import '../bloc/constellation_cubit.dart';
import '../bloc/constellation_tag_lens_cubit.dart';
import '../util/field_search_edit_shortcuts.dart';
import 'constellation_field_item_actions.dart';
import 'constellation_field_search_layout.dart';
import 'constellation_field_search_results.dart';
import 'constellation_anchor_controls.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import 'constellation_no_contacts.dart';
import 'constellation_overflow_group.dart';
import 'constellation_presence_halo_layer.dart';
import 'constellation_request_label.dart';
import 'constellation_request_status_marker.dart';

/// The field as a list (UX6 / §11.3, #253): the map's people, direct
/// contacts first, each with their Requests and Posts as secondary rows, and
/// a name search that filters the list.
///
/// Uses the same snapshot, population, filters, and request ids as the map —
/// not a second query. When [ConstellationCubit.peersCapped] is true,
/// connection paths are suppressed (plain list recovery mode).
///
/// The tag row's selection narrows the list, and a toggle groups it into a
/// section per own tag.
class ConstellationTextView extends StatefulWidget {
  const ConstellationTextView({super.key});

  @override
  State<ConstellationTextView> createState() => _ConstellationTextViewState();
}

class _ConstellationTextViewState extends State<ConstellationTextView> {
  final Set<String> _announcedOverflowAuthors = {};
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final PeopleTagsCase? _peopleTags = GetIt.I.isRegistered<PeopleTagsCase>()
      ? GetIt.I<PeopleTagsCase>()
      : null;
  String _query = '';
  bool _groupByTags = false;
  bool _searching = false;

  late final _cubit = context.read<ConstellationCubit>();
  late final _fieldSearch = _cubit.fieldSearch;

  // The List unmounts while Map is visible. Its controls are independent of
  // the offset saved by the ListView's PageStorageKey.
  late final _controlsKey = (
    'constellation.text.controls',
    context.read<ConstellationCubit>().viewerId,
  );

  @override
  void initState() {
    super.initState();
    final saved = PageStorage.maybeOf(context)?.readState(
      context,
      identifier: _controlsKey,
    );
    if (saved case (final String query, final bool grouped)) {
      _query = _search.text = query;
      _groupByTags = grouped;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchField();
      });
    }
    _search.addListener(() {
      final query = _search.value.committedSearchText;
      if (query != null && query != _query) {
        _updateControls(query: query);
        _searchField();
      }
    });
    _fieldSearch.addListener(_onFieldSearch);
    FocusManager.instance.addEarlyKeyEventHandler(_searchShortcut);
  }

  /// Asks the server like the map does. The names in the list are matched
  /// until the query is long enough for that.
  void _searchField() {
    if (_cubit.fieldSearchCase == null) return;
    if (_query.trim().length < kFieldSearchMinLength) {
      _fieldSearch.close();
      return;
    }
    if (!_fieldSearch.isOpen) _fieldSearch.open();
    _fieldSearch.search(_query);
  }

  /// Leaving the results empties the query; leaving the list keeps it.
  void _onFieldSearch() {
    final searching = _fieldSearch.isOpen;
    if (_searching == searching) return;
    _searching = searching;
    if (!searching &&
        _cubit.state.viewMode == ConstellationViewMode.text &&
        _query.trim().length >= kFieldSearchMinLength) {
      _search.clear();
    }
  }

  void _updateControls({String? query, bool? grouped}) {
    setState(() {
      _query = query ?? _query;
      _groupByTags = grouped ?? _groupByTags;
    });
    PageStorage.maybeOf(context)?.writeState(
      context,
      (_query, _groupByTags),
      identifier: _controlsKey,
    );
  }

  KeyEventResult _searchShortcut(KeyEvent event) =>
      handleFieldSearchEditShortcut(event, _search);

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_searchShortcut);
    _fieldSearch.removeListener(_onFieldSearch);
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lensCubit = maybeConstellationTagLens(context);
    final store = _peopleTags;
    Widget list(ConstellationTagFilter filter) => _buildList(
      context,
      filter: filter,
      ownTagIdsOf:
          lensCubit?.ownTagIdsOf ?? store?.tagsOfPerson ?? (_) => const {},
    );
    Widget filtered() => lensCubit == null
        ? list(const ConstellationTagFilter())
        : BlocBuilder<ConstellationTagLensCubit, ConstellationTagFilter>(
            bloc: lensCubit,
            builder: (context, filter) => list(filter),
          );
    return store == null
        ? filtered()
        : StreamBuilder<void>(
            stream: store.changes,
            builder: (context, _) => filtered(),
          );
  }

  Widget _buildList(
    BuildContext context, {
    required ConstellationTagFilter filter,
    required Set<String> Function(String personId) ownTagIdsOf,
  }) {
    return BlocConsumer<ConstellationCubit, ConstellationState>(
      listenWhen: (previous, current) =>
          previous.graphRevision != current.graphRevision ||
          previous.filterLocation != current.filterLocation ||
          previous.filterTiming != current.filterTiming ||
          previous.filterIncludeUnspecified != current.filterIncludeUnspecified,
      listener: (context, state) {
        final cubit = context.read<ConstellationCubit>();
        for (final authorId in cubit.overflowHiddenCountByAuthor.keys) {
          if (cubit.isSatelliteOverflowExpanded(authorId) &&
              _announcedOverflowAuthors.add(authorId)) {
            unawaited(
              SemanticsService.sendAnnouncement(
                View.of(context),
                constellationOverflowChipCopy(
                  cubit: cubit,
                  authorId: authorId,
                  hiddenCount: cubit.overflowHiddenCountByAuthor[authorId] ?? 0,
                  expanded: true,
                  l10n: L10n.of(context)!,
                ).chipLabel,
                TextDirection.ltr,
              ),
            );
          }
        }
      },
      buildWhen: (previous, current) {
        // Hidden behind the map: skip; switching to the view rebuilds it.
        if (current.viewMode != ConstellationViewMode.text) return false;
        if (previous.viewMode != ConstellationViewMode.text) return true;
        return previous.field != current.field ||
            previous.paths != current.paths ||
            previous.composition != current.composition ||
            previous.graphRevision != current.graphRevision ||
            previous.selectedRequestId != current.selectedRequestId ||
            previous.selectedPersonId != current.selectedPersonId ||
            previous.selectedPhantomId != current.selectedPhantomId ||
            previous.filterLocation != current.filterLocation ||
            previous.filterTiming != current.filterTiming ||
            previous.filterIncludeUnspecified !=
                current.filterIncludeUnspecified ||
            previous.visibility != current.visibility ||
            previous.loadError != current.loadError;
      },
      builder: (context, state) {
        final cubit = context.read<ConstellationCubit>()..noteTextViewBuild();
        final l10n = L10n.of(context)!;
        final tt = context.tt;
        final theme = Theme.of(context);

        if (state.loadError != null && state.field == null) {
          return ScreenLoadErrorPanel(
            details: describeScreenLoadError(
              error: state.loadError!,
              l10n: l10n,
            ),
            onRetry: () => unawaited(cubit.load()),
          );
        }

        final field = state.field;
        if (field == null) {
          return const SizedBox.shrink();
        }

        // The map's people (#253): the viewer only when they have something
        // on the field, everyone else always.
        final people = [
          for (final person in cubit.fieldPeople)
            if (!person.isViewer || _hasRows(cubit, person.id)) person,
        ];
        final phantoms = cubit.shownField?.mapPlaceholders ?? const [];
        if (people.isEmpty &&
            phantoms.isEmpty &&
            !cubit.hasActiveFilters &&
            !cubit.hasHiddenLayers &&
            constellationFieldHasNoContacts(field, cubit.viewerId)) {
          // #252: nobody on the field yet — say what to do, not just
          // "no requests".
          return const ConstellationNoContactsEmptyState();
        }
        if (people.isEmpty && phantoms.isEmpty) {
          final layers = state.visibility;
          final layersOff =
              !layers.requests &&
              !layers.posts &&
              !layers.firstDegree &&
              !layers.secondDegree &&
              !layers.furtherDegrees &&
              (!layers.phantoms || field.mapPlaceholders.isEmpty);
          final message = layersOff
              ? l10n.constellationLayersOff
              : cubit.hasActiveFilters || cubit.hasHiddenLayers
              ? l10n.constellationEmptyFiltered
              : l10n.constellationTextEmptyField;
          return Semantics(
            liveRegion: true,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(tt.screenHPadding),
                child: Text(
                  message,
                  key: const Key('constellation.text.empty'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
          );
        }

        final suppressConnections = cubit.peersCapped;
        final loadedAt = state.loadedAt ?? field.loadedAt;
        final lens = ConstellationTagLens(
          filter: filter,
          people: field.peers,
          ownTagIdsOf: ownTagIdsOf,
          viewerId: cubit.viewerId,
        );
        final taggedPeople = people.where(
          (person) => !lens.isAuthorDimmed(person.id),
        );
        final taggedPhantoms = phantoms.where(filter.matchesPhantom);
        final tagNoMatch =
            lens.isActive && taggedPeople.isEmpty && taggedPhantoms.isEmpty;
        // A search is answered by the results, not by the names in the list.
        final nameQuery = _fieldSearch.isOpen ? '' : _query;
        final matching = [
          for (final person in taggedPeople)
            if (constellationPersonMatches(person, nameQuery)) person,
        ];
        final matchingPhantoms = [
          for (final phantom in taggedPhantoms)
            if (constellationNameMatches(phantom.displayName, nameQuery))
              phantom,
        ];
        final store = _peopleTags;
        final ownTags = {
          for (final tag in store?.tags ?? const <PersonTag>[]) tag.id: tag,
        };
        final placeholderTags = {
          for (final phantom in matchingPhantoms.whereType<Phantom>())
            phantom.id: [
              for (final id in phantom.ownTagIds) ?ownTags[id],
            ],
        };
        final direct = [
          for (final person in matching)
            if (!person.isViewer && person.isDirectContact) person,
        ];
        final others = [
          for (final person in matching)
            if (!person.isViewer && !person.isDirectContact) person,
        ];

        Widget personGroup(ConstellationFieldPerson person) => Padding(
          padding: EdgeInsets.only(bottom: tt.sectionGap),
          child: _PersonRequestGroup(
            person: person,
            suppressConnections: suppressConnections,
            loadedAt: loadedAt,
            selectedRequestId: state.selectedRequestId,
            selectedPersonId: state.selectedPersonId,
            onSelectRequest: cubit.selectRequest,
          ),
        );

        Widget placeholderRow(MapPlaceholder phantom) => _PersonRow(
          rowKey: Key('constellation.text.phantom.${phantom.id}'),
          id: phantom.id,
          name: phantom.displayName,
          privateAvatarObjectKey: phantom.privateAvatarObjectKey,
          showPhantomAvatar: true,
          status: l10n.constellationPhantomStatus,
          tagNames: [
            for (final tag
                in placeholderTags[phantom.id] ?? const <PersonTag>[])
              tag.name,
          ],
          selected: state.selectedPhantomId == phantom.id,
          isNewOnField: cubit.isNewOnField(phantom.id),
          onTap: () => cubit.selectPhantom(phantom.id),
        );

        final items = <Widget>[
          if (suppressConnections)
            Padding(
              padding: EdgeInsets.only(bottom: tt.rowGap),
              child: Text(
                l10n.constellationPlainListNotice,
                key: const Key('constellation.text.plain_list_notice'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (tagNoMatch)
            Semantics(
              liveRegion: true,
              child: TenturaNotice(
                message: l10n.constellationEmptyFiltered,
                messageKey: const Key('constellation.text.empty'),
                actionLabel: l10n.constellationTagsClearAll,
                onAction: maybeConstellationTagLens(context)?.clearAll,
              ),
            )
          else if (matching.isEmpty && matchingPhantoms.isEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                nameQuery.trim().isEmpty
                    ? l10n.constellationFieldSearchPrompt
                    : l10n.constellationSearchNoMatch,
                key: const Key('constellation.text.search.no_match'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          for (final person in matching)
            if (person.isViewer) personGroup(person),
          if (_groupByTags && store != null)
            ..._tagSections(l10n, ownTags, [
              for (final person in matching)
                if (!person.isViewer)
                  (
                    tagIds: ownTagIdsOf(person.id),
                    row: () => personGroup(person),
                  ),
              for (final phantom in matchingPhantoms)
                (
                  tagIds: (placeholderTags[phantom.id] ?? const <PersonTag>[])
                      .map((tag) => tag.id),
                  row: () => placeholderRow(phantom),
                ),
            ])
          else ...[
            // Sections only when the field has both kinds of people.
            if (direct.isNotEmpty && others.isNotEmpty)
              TenturaSectionHeader(
                key: const Key('constellation.text.section.direct'),
                label: l10n.constellationListDirectContacts,
                count: direct.length,
              ),
            for (final person in direct) personGroup(person),
            if (direct.isNotEmpty && others.isNotEmpty)
              TenturaSectionHeader(
                key: const Key('constellation.text.section.others'),
                label: l10n.constellationListOthers,
                count: others.length,
              ),
            for (final person in others) personGroup(person),
            for (final phantom in matchingPhantoms) placeholderRow(phantom),
          ],
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(
                left: tt.screenHPadding,
                top: tt.rowGap,
                right: tt.screenHPadding,
              ),
              child: Row(
                children: [
                  Expanded(
                    // The bar's own tap node must exist before and after
                    // focus: if it appears on focus, web moves the DOM input
                    // under it and the browser drops the typing focus.
                    child: Semantics(
                      container: true,
                      explicitChildNodes: true,
                      child: ValueListenableBuilder(
                        valueListenable: _search,
                        builder: (context, value, _) => SearchBar(
                          key: const Key('constellation.text.search'),
                          controller: _search,
                          focusNode: _searchFocus,
                          onTapOutside: (_) => _searchFocus.unfocus(),
                          hintText: l10n.constellationFieldSearchHint,
                          leading: const Icon(Icons.search),
                          trailing: [
                            if (value.text.isNotEmpty)
                              IconButton(
                                key: const Key(
                                  'constellation.text.search.clear',
                                ),
                                tooltip: l10n.constellationSearchClear,
                                icon: const Icon(Icons.close),
                                onPressed: _search.clear,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (store != null) ...[
                    SizedBox(width: tt.iconTextGap),
                    FilterChip(
                      key: const Key('constellation.text.group_by_tags'),
                      label: Text(l10n.constellationListGroupByTags),
                      selected: _groupByTags,
                      onSelected: (value) => _updateControls(grouped: value),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _ResultsOr(
                input: _searchFocus,
                previewing: state.hasContextPanel,
                child: Semantics(
                  label: l10n.constellationListSemantics,
                  child: ListView.builder(
                    key: const PageStorageKey<String>(
                      'constellation.text.list',
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: tt.screenHPadding,
                      vertical: tt.rowGap,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, index) => items[index],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// A section per own tag in tag order (a person under every tag they
  /// carry), then everyone without an own tag.
  List<Widget> _tagSections(
    L10n l10n,
    Map<String, PersonTag> ownTags,
    List<({Iterable<String> tagIds, Widget Function() row})> people,
  ) {
    final byTag = <String, List<Widget Function()>>{};
    final without = <Widget Function()>[];
    for (final person in people) {
      final tagIds = person.tagIds.where(ownTags.containsKey).toSet();
      if (tagIds.isEmpty) without.add(person.row);
      for (final id in tagIds) {
        (byTag[id] ??= []).add(person.row);
      }
    }

    return [
      for (final tag in ownTags.values)
        if (byTag[tag.id] case final rows?) ...[
          TenturaSectionHeader(
            key: Key('constellation.text.tag_section.${tag.id}'),
            label: tag.name,
            count: rows.length,
          ),
          for (final row in rows) row(),
        ],
      if (without.isNotEmpty) ...[
        TenturaSectionHeader(
          key: const Key('constellation.text.tag_section.none'),
          label: l10n.constellationListWithoutOwnTags,
          count: without.length,
        ),
        for (final row in without) row(),
      ],
    ];
  }

  bool _hasRows(ConstellationCubit cubit, String personId) =>
      cubit.discoverableRequestsForPerson(personId).isNotEmpty ||
      cubit.postsForPerson(personId).isNotEmpty;
}

/// The results of the Field search in place of the list, while there is a
/// search and no preview needs the room.
class _ResultsOr extends StatelessWidget {
  const _ResultsOr({
    required this.input,
    required this.previewing,
    required this.child,
  });

  final FocusNode input;
  final bool previewing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final wide = ConstellationFieldSearchLayout.isWideOf(context);
    final search = context.read<ConstellationCubit>().fieldSearch;
    return ListenableBuilder(
      listenable: search,
      builder: (context, _) => search.isOpen && (wide || !previewing)
          ? ConstellationFieldSearchResults(
              input: input,
              padding: EdgeInsets.only(
                right: previewing
                    ? tt.graphPersonContextWidth + tt.screenHPadding
                    : 0,
              ),
            )
          : child,
    );
  }
}

class _PersonRequestGroup extends StatelessWidget {
  const _PersonRequestGroup({
    required this.person,
    required this.suppressConnections,
    required this.loadedAt,
    required this.selectedRequestId,
    required this.selectedPersonId,
    required this.onSelectRequest,
  });

  final ConstellationFieldPerson person;
  final bool suppressConnections;
  final DateTime loadedAt;
  final String? selectedRequestId;
  final String? selectedPersonId;
  final ValueChanged<String?> onSelectRequest;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ConstellationCubit>();
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final authorId = person.id;
    final profile = cubit.profileForPersonId(authorId);
    final shownName = constellationFieldPersonShownName(
      person: person,
      liveProfile: profile,
    );

    final eligible = cubit.discoverableRequestsForPerson(authorId);
    final visibleIds = cubit.isSatelliteOverflowExpanded(authorId)
        ? eligible.map((request) => request.id).toList()
        : [
            for (final request in eligible)
              if (cubit.displayedRequestIds.contains(request.id)) request.id,
          ];
    final hiddenCount = cubit.overflowHiddenCountByAuthor[authorId] ?? 0;
    final posts = cubit.postsForPerson(authorId);
    final paths = cubit.state.paths;

    final rows = <Widget>[
      for (final request in eligible)
        if (visibleIds.contains(request.id))
          _RequestTile(
            request: request,
            selected: selectedRequestId == request.id,
            connectionLabel: suppressConnections || paths == null
                ? null
                : constellationConnectionLabelText(
                    l10n,
                    throughPeerName: _throughPeerName(cubit, request),
                  ),
            loadedAt: loadedAt,
            onSelect: () => onSelectRequest(request.id),
          ),
      for (final post in posts)
        _PostTile(
          post: post,
          selected: selectedRequestId == post.id,
          onSelect: () => onSelectRequest(post.id),
        ),
    ];

    return Semantics(
      container: true,
      header: true,
      label: shownName,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        key: Key('constellation.text.person.$authorId'),
        children: [
          _PersonRow(
            rowKey: Key('constellation.text.person_row.$authorId'),
            id: authorId,
            name: shownName,
            profile: profile,
            isViewer: person.isViewer,
            privateAvatarObjectKey: cubit.privateAvatarObjectKeyForPerson(
              authorId,
            ),
            selected: selectedPersonId == authorId,
            isNewOnField: cubit.isNewOnField(authorId),
            onTap: person.isViewer ? null : () => cubit.selectPerson(authorId),
          ),
          if (person.contactOnly)
            Padding(
              padding: EdgeInsets.only(bottom: tt.tightGap),
              child: TenturaMetaText(
                l10n.constellationContactOnlyNote,
                key: Key('constellation.text.contact_only.$authorId'),
                maxLines: 3,
              ),
            ),
          TenturaTechCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) Divider(height: tt.tightGap, color: tt.divider),
                  rows[i],
                ],
                if (hiddenCount > 0)
                  Padding(
                    padding: EdgeInsetsDirectional.only(top: tt.tightGap),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstellationOverflowGroup(
                        authorId: authorId,
                        authorName: shownName,
                        hiddenCount: hiddenCount,
                        textOnly: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String? _throughPeerName(
    ConstellationCubit cubit,
    ConstellationRequest request,
  ) {
    final paths = cubit.state.paths;
    if (paths == null) {
      return null;
    }
    final throughPeerId = constellationConnectionThroughPeerId(
      egoId: cubit.viewerId,
      authorId: request.authorId,
      parent: paths.parent,
    );
    if (throughPeerId == null) {
      return null;
    }
    return cubit.profileForPersonId(throughPeerId)?.shownName;
  }
}

/// A person's own row: avatar and name; tapping opens their person panel.
class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.rowKey,
    required this.id,
    required this.name,
    required this.privateAvatarObjectKey,
    required this.selected,
    required this.onTap,
    this.profile,
    this.isViewer = false,
    this.isNewOnField = false,
    this.status,
    this.tagNames = const [],
    this.showPhantomAvatar = false,
  });

  final Key rowKey;
  final String id;
  final String name;
  final Profile? profile;
  final bool isViewer;
  final String? privateAvatarObjectKey;
  final bool showPhantomAvatar;
  final bool selected;
  final bool isNewOnField;
  final String? status;
  final List<String> tagNames;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ConstellationPersonPresenceBuilder(
    personId: isViewer || profile == null ? null : id,
    builder: _buildRow,
  );

  Widget _buildRow(BuildContext context, bool online) {
    final tt = context.tt;
    final theme = Theme.of(context);
    final l10n = L10n.of(context)!;
    final profile = this.profile;
    final status = this.status ?? (online ? l10n.chatPresenceOnline : null);
    final label = Text(
      name,
      style: theme.textTheme.titleSmall?.copyWith(
        color: selected ? theme.colorScheme.primary : null,
      ),
      maxLines: status == null ? null : 1,
      overflow: TextOverflow.ellipsis,
    );
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: isNewOnField ? l10n.constellationFieldNewSemantics(name) : null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: rowKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(tt.cardRadius),
          child: Padding(
            padding: EdgeInsets.only(
              bottom: status == null ? tt.tightGap : tt.rowGap,
            ),
            child: Row(
              children: [
                if (profile != null ||
                    privateAvatarObjectKey != null ||
                    showPhantomAvatar) ...[
                  if (showPhantomAvatar && profile == null)
                    PrivatePersonAvatar.phantom(
                      size: tt.avatarTinySize,
                      displayName: name,
                      objectKey: privateAvatarObjectKey,
                    )
                  else
                    PrivatePersonAvatar(
                      objectKey: privateAvatarObjectKey,
                      size: tt.avatarTinySize,
                      fallback: profile == null
                          ? const SizedBox.shrink()
                          : TenturaAvatar.tiny(
                              profile: profile,
                              isSelf: isViewer,
                            ),
                    ),
                  SizedBox(width: tt.avatarTextGap),
                ],
                Expanded(
                  child: status == null
                      ? label
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            label,
                            TenturaMetaText(status),
                            for (final tagName in tagNames)
                              TenturaMetaText(tagName),
                          ],
                        ),
                ),
                if (isNewOnField) ...[
                  SizedBox(width: tt.avatarTextGap),
                  TenturaStatusText(
                    l10n.constellationFieldNewChip,
                    tone: TenturaTone.info,
                    key: Key('constellation.text.new_chip.$id'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Title line with optional trailing unread dot (#256 xdle.5).
class _ConstellationFieldListBeaconTitleRow extends StatelessWidget {
  const _ConstellationFieldListBeaconTitleRow({
    required this.title,
    required this.hasUnread,
    required this.beaconId,
    this.trailingBeforeDot = const [],
  });

  final String title;
  final bool hasUnread;
  final String beaconId;
  final List<Widget> trailingBeforeDot;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            title,
            style: TenturaText.titleSmall(tt.text).copyWith(
              fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...trailingBeforeDot,
        if (hasUnread) ...[
          SizedBox(width: tt.iconTextGap),
          TenturaUnreadDot(
            key: Key('constellation.text.unreadDot.$beaconId'),
            ringColor: tt.bg,
          ),
        ],
      ],
    );
  }
}

/// A Post on the field, a secondary row under its author (#253).
class _PostTile extends StatelessWidget {
  const _PostTile({
    required this.post,
    required this.selected,
    required this.onSelect,
  });

  final ConstellationPost post;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final theme = Theme.of(context);
    final hasUnread = post.hasUnread;
    final titleLabel =
        '${l10n.constellationListPostLabel}. ${post.rootExcerpt}';
    return Semantics(
      button: true,
      selected: selected,
      label: hasUnread
          ? l10n.constellationFieldUnreadBeaconSemantics(titleLabel)
          : titleLabel,
      excludeSemantics: true,
      child: Material(
        key: Key('constellation.text.post.${post.id}'),
        type: selected ? MaterialType.canvas : MaterialType.transparency,
        color: selected ? tt.selection : null,
        borderRadius: BorderRadius.circular(tt.cardRadius),
        child: Padding(
          padding: tt.cardPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: InkWell(
                  onTap: onSelect,
                  borderRadius: BorderRadius.circular(tt.cardRadius),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.chat_bubble_outline,
                        size: tt.iconSize,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      SizedBox(width: tt.iconTextGap),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ConstellationFieldListBeaconTitleRow(
                              title: post.rootExcerpt,
                              hasUnread: hasUnread,
                              beaconId: post.id,
                            ),
                            if (post.expiresAt != null) ...[
                              SizedBox(height: tt.tightGap),
                              PostLifetimeTicker(
                                expiresAt: post.expiresAt,
                                archived: !constellationPostActive(
                                  post,
                                  RelativeTimestampTicker.now(),
                                ),
                                builder: (context, metadata) {
                                  if (metadata.isEmpty) {
                                    return const SizedBox.shrink();
                                  }
                                  return TenturaStatusText(
                                    metadata.label,
                                    tone: metadata.tone,
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ConstellationFieldItemOverflowMenu(
                targetKind: ConstellationFieldTargetKind.post,
                beaconId: post.id,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({
    required this.request,
    required this.selected,
    required this.connectionLabel,
    required this.loadedAt,
    required this.onSelect,
  });

  final ConstellationRequest request;
  final bool selected;
  final String? connectionLabel;
  final DateTime loadedAt;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final held = constellationHeldAnnotation(l10n, request);
    final card = constellationRequestCardText(
      l10n,
      request,
      now: loadedAt,
    );
    final meta = card.meta;
    final cubit = context.read<ConstellationCubit>();
    final isPinned = cubit.isAnchored(
      ConstellationAnchorTarget.beacon(request.id),
    );
    final markerSemantics = constellationRequestMarkerSemantics(
      l10n: l10n,
      tt: tt,
      rawStatus: request.status,
      isPinned: isPinned,
    );

    final hasUnread = request.hasUnread;

    return Semantics(
      button: true,
      selected: selected,
      identifier: TestIds.constellationTextRequest(request.id),
      label: [
        if (hasUnread)
          l10n.constellationFieldUnreadBeaconSemantics(card.title)
        else
          card.title,
        ?meta,
        if (connectionLabel != null) connectionLabel,
        ?held,
        ...markerSemantics,
      ].join('. '),
      child: Material(
        key: Key('constellation.text.request.${request.id}'),
        type: selected ? MaterialType.canvas : MaterialType.transparency,
        color: selected ? tt.selection : null,
        borderRadius: BorderRadius.circular(tt.cardRadius),
        child: Padding(
          padding: tt.cardPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: onSelect,
                      borderRadius: BorderRadius.circular(tt.cardRadius),
                      child: ExcludeSemantics(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // The card is read once, by its label (#678); the
                            // visible title, meta and status are excluded.
                            _ConstellationFieldListBeaconTitleRow(
                              title: card.title,
                              hasUnread: hasUnread,
                              beaconId: request.id,
                              trailingBeforeDot: [
                                ConstellationRequestStatusMarker(
                                  rawStatus: request.status,
                                  isPinned: isPinned,
                                  showStatusTooltip: true,
                                ),
                              ],
                            ),
                            if (meta != null)
                              Text(
                                meta,
                                style: TenturaText.meta(tt.textMuted),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  ConstellationFieldItemOverflowMenu(
                    targetKind: ConstellationFieldTargetKind.request,
                    beaconId: request.id,
                  ),
                ],
              ),
              SizedBox(height: tt.tightGap),
              ConstellationAnchorTargetButton(
                target: ConstellationAnchorTarget.beacon(request.id),
              ),
              if (connectionLabel != null) ...[
                SizedBox(height: tt.tightGap),
                ExcludeSemantics(
                  child: Text(
                    connectionLabel!,
                    key: Key('constellation.text.connection.${request.id}'),
                    style: TenturaText.meta(tt.textMuted),
                  ),
                ),
              ],
              if (held != null) ...[
                SizedBox(height: tt.tightGap),
                ExcludeSemantics(
                  child: TenturaStatusText(
                    held,
                    tone: TenturaTone.info,
                    maxLines: 2,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
