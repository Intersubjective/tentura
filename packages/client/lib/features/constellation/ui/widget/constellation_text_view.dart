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
import 'constellation_field_item_actions.dart';
import 'constellation_anchor_controls.dart';
import '../../domain/entity/constellation_field_target_kind.dart';
import 'constellation_no_contacts.dart';
import 'constellation_overflow_group.dart';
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
  final PeopleTagsCase? _peopleTags = GetIt.I.isRegistered<PeopleTagsCase>()
      ? GetIt.I<PeopleTagsCase>()
      : null;
  String _query = '';
  bool _groupByTags = false;

  @override
  void dispose() {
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
      ownTagIdsOf: lensCubit?.ownTagIdsOf ?? store?.tagsOfPerson,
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
    required Set<String> Function(String personId)? ownTagIdsOf,
  }) {
    return BlocConsumer<ConstellationCubit, ConstellationState>(
      listenWhen: (previous, current) =>
          previous.graphRevision != current.graphRevision ||
          previous.filterCapabilitySlugs != current.filterCapabilitySlugs ||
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
            previous.filterCapabilitySlugs != current.filterCapabilitySlugs ||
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
          return Semantics(
            liveRegion: true,
            label: l10n.constellationEmptyFiltered,
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(tt.screenHPadding),
                child: Text(
                  cubit.hasActiveFilters || cubit.hasHiddenLayers
                      ? l10n.constellationEmptyFiltered
                      : l10n.constellationTextEmptyField,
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
          ownTagIdsOf: ownTagIdsOf ?? (_) => const {},
          viewerId: cubit.viewerId,
        );
        final matching = [
          for (final person in people)
            if (constellationPersonMatches(person, _query) &&
                !lens.isAuthorDimmed(person.id))
              person,
        ];
        final matchingPhantoms = [
          for (final phantom in phantoms)
            if (constellationNameMatches(phantom.displayName, _query)) phantom,
        ];
        final store = _peopleTags;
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
          if (matching.isEmpty && matchingPhantoms.isEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                _query.trim().isEmpty
                    ? l10n.constellationFieldSearchPrompt
                    : l10n.constellationSearchNoMatch,
                key: const Key('constellation.text.search.no_match'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          for (final person in matching)
            if (person.isViewer) personGroup(person),
          if (_groupByTags && store != null)
            ..._tagSections(
              l10n,
              store,
              [
                for (final person in matching)
                  if (!person.isViewer) person,
              ],
              personGroup,
            )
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
          ],
          for (final phantom in matchingPhantoms)
            Padding(
              key: Key('constellation.text.phantom.${phantom.id}'),
              padding: EdgeInsets.only(bottom: tt.rowGap),
              child: Row(
                children: [
                  PrivatePersonAvatar(
                    objectKey: phantom.privateAvatarObjectKey,
                    size: tt.avatarTinySize,
                    fallback: const SizedBox.shrink(),
                  ),
                  if (phantom.privateAvatarObjectKey != null)
                    SizedBox(width: tt.avatarTextGap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          phantom.displayName,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        TenturaMetaText(l10n.constellationPhantomStatus),
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
                    child: SearchBar(
                      key: const Key('constellation.text.search'),
                      controller: _search,
                      hintText: l10n.constellationFieldSearchHint,
                      leading: const Icon(Icons.search),
                      trailing: [
                        if (_query.isNotEmpty)
                          IconButton(
                            key: const Key('constellation.text.search.clear'),
                            tooltip: l10n.constellationSearchClear,
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          ),
                      ],
                      onChanged: (value) => setState(() => _query = value),
                    ),
                  ),
                  if (store != null) ...[
                    SizedBox(width: tt.iconTextGap),
                    FilterChip(
                      key: const Key('constellation.text.group_by_tags'),
                      label: Text(l10n.constellationListGroupByTags),
                      selected: _groupByTags,
                      onSelected: (value) =>
                          setState(() => _groupByTags = value),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: Semantics(
                label: l10n.constellationListSemantics,
                child: ListView.builder(
                  key: const PageStorageKey<String>('constellation.text.list'),
                  padding: EdgeInsets.symmetric(
                    horizontal: tt.screenHPadding,
                    vertical: tt.rowGap,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) => items[index],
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
    PeopleTagsCase store,
    List<ConstellationFieldPerson> people,
    Widget Function(ConstellationFieldPerson person) personGroup,
  ) {
    final tagged = store.taggedIds;
    final without = [
      for (final person in people)
        if (!tagged.contains(person.id)) person,
    ];
    return [
      for (final tag in store.tags)
        ..._tagSection(tag, store.peopleInTag(tag.id), people, personGroup),
      if (without.isNotEmpty) ...[
        TenturaSectionHeader(
          key: const Key('constellation.text.tag_section.none'),
          label: l10n.constellationListWithoutOwnTags,
          count: without.length,
        ),
        for (final person in without) personGroup(person),
      ],
    ];
  }

  List<Widget> _tagSection(
    PersonTag tag,
    Set<String> memberIds,
    List<ConstellationFieldPerson> people,
    Widget Function(ConstellationFieldPerson person) personGroup,
  ) {
    final members = [
      for (final person in people)
        if (memberIds.contains(person.id)) person,
    ];
    return [
      TenturaSectionHeader(
        key: Key('constellation.text.tag_section.${tag.id}'),
        label: tag.name,
        count: members.length,
      ),
      for (final person in members) personGroup(person),
    ];
  }

  bool _hasRows(ConstellationCubit cubit, String personId) =>
      cubit.discoverableRequestsForPerson(personId).isNotEmpty ||
      cubit.postsForPerson(personId).isNotEmpty;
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

    return Semantics(
      container: true,
      header: true,
      label: shownName,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        key: Key('constellation.text.person.$authorId'),
        children: [
          _PersonRow(
            person: person,
            profile: profile,
            privateAvatarObjectKey: cubit.privateAvatarObjectKeyForPerson(
              authorId,
            ),
            selected: selectedPersonId == authorId,
            isNewOnField: cubit.fieldPersonById(authorId)?.isNew ?? false,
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
          if (hiddenCount > 0)
            Padding(
              padding: EdgeInsets.only(top: tt.tightGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstellationOverflowGroup(
                  authorId: authorId,
                  authorName: shownName,
                  hiddenCount: hiddenCount,
                ),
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
    required this.person,
    required this.profile,
    required this.privateAvatarObjectKey,
    required this.selected,
    required this.isNewOnField,
    required this.onTap,
  });

  final ConstellationFieldPerson person;
  final Profile? profile;
  final String? privateAvatarObjectKey;
  final bool selected;
  final bool isNewOnField;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    final theme = Theme.of(context);
    final l10n = L10n.of(context)!;
    final profile = this.profile;
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: isNewOnField
          ? l10n.constellationFieldNewSemantics(
              constellationFieldPersonShownName(
                person: person,
                liveProfile: profile,
              ),
            )
          : null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: Key('constellation.text.person_row.${person.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(tt.cardRadius),
          child: Padding(
            padding: EdgeInsets.only(bottom: tt.tightGap),
            child: Row(
              children: [
                if (profile != null) ...[
                  PrivatePersonAvatar(
                    objectKey: privateAvatarObjectKey,
                    size: tt.avatarTinySize,
                    fallback: TenturaAvatar.tiny(
                      profile: profile,
                      isSelf: person.isViewer,
                    ),
                  ),
                  SizedBox(width: tt.avatarTextGap),
                ],
                Expanded(
                  child: Text(
                    constellationFieldPersonShownName(
                      person: person,
                      liveProfile: profile,
                    ),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: selected ? theme.colorScheme.primary : null,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isNewOnField) ...[
                  SizedBox(width: tt.avatarTextGap),
                  TenturaStatusText(
                    l10n.constellationFieldNewChip,
                    tone: TenturaTone.info,
                    key: Key('constellation.text.new_chip.${person.id}'),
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

/// Trailing unread marker for Field list beacon rows (#256 xdle.5, #258).
class _ConstellationFieldListUnreadDot extends StatelessWidget {
  const _ConstellationFieldListUnreadDot({required this.beaconId});

  final String beaconId;

  static Key dotKey(String beaconId) =>
      Key('constellation.text.unreadDot.$beaconId');

  @override
  Widget build(BuildContext context) {
    final tt = context.tt;
    return DecoratedBox(
      key: dotKey(beaconId),
      decoration: BoxDecoration(
        color: tt.info,
        shape: BoxShape.circle,
        border: Border.all(color: tt.bg, width: tt.tightGap),
      ),
      child: SizedBox.square(dimension: tt.unreadDotSize),
    );
  }
}

TextStyle _constellationFieldListBeaconTitleStyle(
  ThemeData theme, {
  required bool hasUnread,
}) {
  final base = theme.textTheme.bodyMedium!;
  return base.copyWith(
    fontWeight: hasUnread ? FontWeight.w600 : FontWeight.w400,
  );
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
    final theme = Theme.of(context);
    final tt = context.tt;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            title,
            style: _constellationFieldListBeaconTitleStyle(
              theme,
              hasUnread: hasUnread,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...trailingBeforeDot,
        if (hasUnread) ...[
          SizedBox(width: tt.iconTextGap),
          _ConstellationFieldListUnreadDot(beaconId: beaconId),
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
        color: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
            : theme.colorScheme.surfaceContainerHighest,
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
                                builder: (context, label) {
                                  if (label.isEmpty) {
                                    return const SizedBox.shrink();
                                  }
                                  return Text(
                                    label,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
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
    final theme = Theme.of(context);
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
        color: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
            : theme.colorScheme.surfaceContainerHighest,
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
                                ),
                              ],
                            ),
                            if (meta != null)
                              Text(
                                meta,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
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
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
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
