import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../domain/constellation_people.dart';
import '../../domain/entity/constellation_field_search_result.dart';
import '../bloc/constellation_cubit.dart';
import 'constellation_create_entry.dart';
import 'person_search_quote.dart';

/// Most people a name search lists at once; typing narrows it further.
const kConstellationPersonSearchLimit = 200;

/// The answer of the Field search (#255), shared by Field and Overview:
/// people, Requests and Posts via `fieldSearch`, with local people matching as
/// an offline fallback (#253).
class ConstellationFieldSearchResults extends StatefulWidget {
  const ConstellationFieldSearchResults({
    required this.input,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// The field of the query. It takes the keyboard back when the row that had
  /// it is no longer among the results.
  final FocusNode input;

  final EdgeInsets padding;

  @override
  State<ConstellationFieldSearchResults> createState() =>
      _ConstellationFieldSearchResultsState();
}

class _ConstellationFieldSearchResultsState
    extends State<ConstellationFieldSearchResults> {
  late final _session = context.read<ConstellationCubit>().fieldSearch;
  late final _scroll = ScrollController(
    initialScrollOffset: _session.scrollOffset,
    keepScrollOffset: false,
  );
  final _rowFocus = <String, FocusNode>{};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _session.scrollOffset = _scroll.offset);
  }

  FocusNode _focusOf(String row) => _rowFocus[row] ??= FocusNode();

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _rowFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _restoreFocus(String row) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _session.restoreResultsCamera();
      final node = _rowFocus[row];
      (node?.context == null ? widget.input : node!).requestFocus();
    });
  }

  EdgeInsets _cameraInsets(
    BuildContext context,
    ConstellationCubit cubit, {
    bool panel = true,
  }) => cubit.fieldCameraViewportInsets(context, contextPanelVisible: panel);

  void _pickPerson(
    BuildContext context,
    ConstellationCubit cubit,
    String row,
    String id,
  ) => _session.pick(
    row: row,
    id: id,
    preserveCamera: true,
    select: () => cubit.pickFieldSearchPerson(
      id,
      insets: _cameraInsets(context, cubit),
    ),
  );

  void _pickBeacon(
    BuildContext context,
    ConstellationCubit cubit,
    String row,
    ConstellationFieldSearchRequestHit hit, {
    required bool isPost,
  }) => _session.pick(
    row: row,
    id: hit.id,
    select: () => cubit.pickFieldSearchBeacon(
      hit: hit,
      insets: _cameraInsets(context, cubit),
      isPost: isPost,
    ),
  );

  void _pickPhantom(
    BuildContext context,
    ConstellationCubit cubit,
    String row,
    String id,
  ) => _session.pick(
    row: row,
    id: id,
    select: () => cubit.focusPhantom(
      id,
      insets: _cameraInsets(context, cubit, panel: false),
    ),
  );

  List<ConstellationFieldPerson> _localPeopleMatches(
    ConstellationCubit cubit,
    String rawQuery, {
    required String viewerId,
  }) {
    return [
      for (final person in cubit.fieldPeople)
        if (person.id != viewerId &&
            constellationPersonMatches(person, rawQuery))
          person,
    ];
  }

  String? _fieldPersonLabel(ConstellationCubit cubit, String personId) =>
      cubit.profileForPersonId(personId)?.shownName ??
      cubit.fieldPersonById(personId)?.displayName;

  String _beaconSubtitle(
    L10n l10n,
    ConstellationCubit cubit, {
    required String authorId,
    required DateTime lastActivityAt,
    required int status,
    required bool hidden,
    required ConstellationFieldSearchReason reason,
  }) {
    final parts = <String>[
      if (reason == ConstellationFieldSearchReason.semantic)
        l10n.constellationFieldSearchRelated,
      if (_fieldPersonLabel(cubit, authorId) case final String name) name,
    ];
    if (hidden) {
      parts.add(l10n.constellationFieldSearchStatusHidden);
    } else if (!BeaconStatus.fromSmallint(status).isOpenFamily) {
      parts.add(l10n.constellationFieldSearchStatusClosed);
    } else {
      parts.add(
        dateFormatDay(lastActivityAt, locale: l10n.localeName),
      );
    }
    return parts.join(' · ');
  }

  Widget _groupHeader(String label) => Semantics(
    container: true,
    header: true,
    label: label,
    child: TenturaSectionHeader(
      spacing: SectionSpacing.separated,
      label: label,
    ),
  );

  Widget _emptyResult(
    BuildContext context, {
    required bool onlyViewer,
    required VoidCallback? onAddPerson,
  }) {
    final l10n = L10n.of(context)!;
    final (title, body) = switch (_session.results.emptyReason) {
      _ when onlyViewer => (l10n.constellationFieldSearchSelfOnly, null),
      ConstellationFieldSearchEmptyReason.noVisiblePeople => (
        l10n.constellationFieldSearchNoPeople,
        null,
      ),
      ConstellationFieldSearchEmptyReason.noVisibleStatements => (
        l10n.constellationFieldSearchNoStatements,
        l10n.constellationFieldSearchNoStatementsExample,
      ),
      ConstellationFieldSearchEmptyReason.noMatches || null => (
        l10n.constellationFieldSearchNoResults,
        l10n.constellationFieldSearchNoResultsAdvice,
      ),
    };
    final emptyReason = _session.results.emptyReason;
    final canInvite =
        !onlyViewer &&
        emptyReason == ConstellationFieldSearchEmptyReason.noVisiblePeople;
    final canAdd =
        onAddPerson != null &&
        !onlyViewer &&
        (canInvite ||
            emptyReason == ConstellationFieldSearchEmptyReason.noMatches);
    void openInvitations() {
      _session.close();
      unawaited(GetIt.I<AppNavigator>().openInvitations());
    }

    return TenturaEmptyState(
      key: const Key('constellation.field_search.empty'),
      icon: Icons.search_off,
      title: title,
      body: body,
      inline: true,
      actionLabel: canAdd
          ? l10n.personCreateEntry
          : canInvite
          ? l10n.constellationFieldSearchInvite
          : null,
      onAction: canAdd
          ? onAddPerson
          : canInvite
          ? openInvitations
          : null,
      secondaryActionLabel: canAdd && canInvite
          ? l10n.constellationFieldSearchInvite
          : null,
      onSecondaryAction: canAdd && canInvite ? openInvitations : null,
    );
  }

  Widget _nextPageControl(BuildContext context) {
    final l10n = L10n.of(context)!;
    void load() => unawaited(_session.loadNextPage());
    return switch (_session.nextPage) {
      FieldSearchNextPage.loading => _progress(context),
      FieldSearchNextPage.failed => TenturaNotice.bar(
        message: l10n.constellationFieldSearchMoreFailed,
        actionLabel: l10n.constellationFieldSearchShowMore,
        onAction: load,
      ),
      FieldSearchNextPage.idle => Center(
        child: TenturaTextAction(
          label: l10n.constellationFieldSearchShowMore,
          minInteractive: true,
          onPressed: load,
        ),
      ),
    };
  }

  Widget _progress(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: context.tt.rowGap),
    child: const Center(child: TenturaCircularProgress()),
  );

  Iterable<Widget> _localPeopleSuggestions(
    BuildContext context,
    ConstellationCubit cubit,
    List<ConstellationFieldPerson> matches, {
    bool grouped = false,
  }) sync* {
    final l10n = L10n.of(context)!;
    if (matches.isEmpty) {
      yield ListTile(
        key: const Key('constellation.search.no_match'),
        title: Text(l10n.constellationFieldSearchNoResults),
      );
      return;
    }
    if (grouped) {
      yield _groupHeader(l10n.constellationFieldSearchPeople);
    }
    for (final person in matches.take(kConstellationPersonSearchLimit)) {
      yield _PersonSuggestion(
        person: person,
        focusNode: _focusOf('person.${person.id}'),
        profile: cubit.profileForPersonId(person.id),
        privateAvatarObjectKey: cubit.privateAvatarObjectKeyForPerson(
          person.id,
        ),
        onTap: () =>
            _pickPerson(context, cubit, 'person.${person.id}', person.id),
      );
    }
  }

  List<Widget> _rows(BuildContext context, ConstellationCubit cubit) {
    final query = _session.query;
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final viewerId = cubit.viewerId;
    final results = _session.results;
    final noteSubjects = _session.isResolved
        ? results.noteSubjects
        : const <PersonNoteSubject>[];
    final notePhantomIds = {
      for (final subject in noteSubjects)
        if (subject case PhantomNoteSubject(:final id)) id,
    };

    final placeholders =
        cubit.shownField?.mapPlaceholders ?? const <MapPlaceholder>[];
    final nameMatchedPhantomIds = {
      for (final phantom in placeholders)
        if (constellationNameMatches(phantom.displayName, query)) phantom.id,
    };
    final phantomSuggestions = [
      for (final phantom in placeholders)
        if (nameMatchedPhantomIds.contains(phantom.id) ||
            notePhantomIds.contains(phantom.id))
          ListTile(
            key: Key('constellation.field_search.phantom.${phantom.id}'),
            focusNode: _focusOf('phantom.${phantom.id}'),
            leading: PrivatePersonAvatar.phantom(
              objectKey: phantom.privateAvatarObjectKey,
              size: tt.metadataAvatarSize,
              displayName: phantom.displayName,
              emoji: switch (phantom) {
                Phantom(:final emoji) => emoji,
                SharedPhantom() => null,
              },
            ),
            title: Text(phantom.displayName, overflow: TextOverflow.ellipsis),
            subtitle: Text(l10n.constellationPhantomStatus),
            onTap: () => _pickPhantom(
              context,
              cubit,
              'phantom.${phantom.id}',
              phantom.id,
            ),
          ),
    ];

    if (cubit.fieldSearchCase == null) {
      final localPeople = _localPeopleMatches(cubit, query, viewerId: viewerId);
      return [
        if (localPeople.isNotEmpty || phantomSuggestions.isEmpty)
          ..._localPeopleSuggestions(context, cubit, localPeople),
        ...phantomSuggestions,
      ];
    }

    if (query.isEmpty) {
      return [
        ListTile(
          key: const Key('constellation.field_search.prompt'),
          title: Text(l10n.constellationFieldSearchPrompt),
        ),
      ];
    }

    if (query.length < kFieldSearchMinLength) {
      return [
        ListTile(
          key: const Key('constellation.field_search.short_query'),
          title: Text(l10n.constellationFieldSearchMinChars),
        ),
      ];
    }

    if (!_session.isResolved) {
      return [
        _progress(context),
      ];
    }

    final useOfflinePeople =
        _session.error != null || cubit.fieldSearchCase == null;
    final serverPeople = results.people;
    final noteUserIds = {
      for (final subject in noteSubjects)
        if (subject case UserNoteSubject(:final id)) id,
    };
    final seen = {viewerId};
    final serverPeopleFiltered = [
      for (final hit in serverPeople)
        if (seen.add(hit.id)) hit,
      for (final person in cubit.fieldPeople)
        if (noteUserIds.contains(person.id) && seen.add(person.id))
          ConstellationFieldSearchPersonHit(id: person.id),
    ];
    final localPeople = useOfflinePeople
        ? _localPeopleMatches(cubit, query, viewerId: viewerId)
        : const <ConstellationFieldPerson>[];

    final widgets = <Widget>[];

    if (useOfflinePeople) {
      if (_session.error != null) {
        widgets.add(
          ListTile(
            key: const Key('constellation.field_search.error'),
            title: Text(l10n.constellationFieldSearchUnavailable),
          ),
        );
      }
      if (localPeople.isNotEmpty || phantomSuggestions.isEmpty) {
        widgets.addAll(
          _localPeopleSuggestions(
            context,
            cubit,
            localPeople,
            grouped: true,
          ),
        );
      }
      return [...widgets, ...phantomSuggestions];
    }

    final closestOnly =
        serverPeopleFiltered.isNotEmpty &&
        serverPeopleFiltered.every(
          (hit) => hit.reason == ConstellationFieldSearchReason.semantic,
        );
    if (serverPeopleFiltered.isNotEmpty) {
      widgets.add(
        _groupHeader(
          closestOnly
              ? l10n.constellationFieldSearchClosestStatements
              : l10n.constellationFieldSearchPeople,
        ),
      );
      for (final hit in serverPeopleFiltered) {
        final row = 'person.${hit.id}';
        final name =
            _fieldPersonLabel(cubit, hit.id) ??
            hit.displayName ??
            hit.handle ??
            hit.id;
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.$row'),
            focusNode: _focusOf(row),
            leading: PrivatePersonAvatar.phantom(
              objectKey: cubit.privateAvatarObjectKeyForPerson(hit.id),
              size: tt.metadataAvatarSize,
              displayName: name,
            ),
            title: Text(name, overflow: TextOverflow.ellipsis),
            subtitle: switch (hit.quote) {
              null => null,
              final quote => PersonSearchQuote(
                quote: quote,
                isSelfDescription: hit.isSelfDescription,
                name: name,
              ),
            },
            onTap: () => _pickPerson(context, cubit, row, hit.id),
          ),
        );
      }
    }

    if (closestOnly) {
      widgets.add(
        TenturaNotice.bar(message: l10n.constellationFieldSearchWeakHint),
      );
    }

    widgets.addAll(phantomSuggestions);

    if (_session.results.requests.isNotEmpty) {
      widgets.add(
        _groupHeader(l10n.constellationFieldSearchRequests),
      );
      for (final hit in _session.results.requests) {
        final row = 'request.${hit.id}';
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.$row'),
            focusNode: _focusOf(row),
            leading: Icon(Icons.assignment_outlined, size: tt.iconSize),
            title: Text(hit.title, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              _beaconSubtitle(
                l10n,
                cubit,
                authorId: hit.authorId,
                lastActivityAt: hit.lastActivityAt,
                status: hit.status,
                hidden: hit.hidden,
                reason: hit.reason,
              ),
            ),
            onTap: () => _pickBeacon(context, cubit, row, hit, isPost: false),
          ),
        );
      }
    }

    if (_session.results.posts.isNotEmpty) {
      widgets.add(
        _groupHeader(l10n.constellationFieldSearchPosts),
      );
      for (final hit in _session.results.posts) {
        final row = 'post.${hit.id}';
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.$row'),
            focusNode: _focusOf(row),
            leading: Icon(Icons.article_outlined, size: tt.iconSize),
            title: Text.rich(
              searchMatchSpan(
                context,
                hit.rootExcerpt,
                RegExp(
                      RegExp.escape(_session.query),
                      caseSensitive: false,
                      unicode: true,
                    )
                    .allMatches(hit.rootExcerpt)
                    .map((m) => (start: m.start, end: m.end)),
              ),
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _beaconSubtitle(
                l10n,
                cubit,
                authorId: hit.authorId,
                lastActivityAt: hit.lastActivityAt,
                status: hit.status,
                hidden: hit.hidden,
                reason: hit.reason,
              ),
            ),
            onTap: () => _pickBeacon(
              context,
              cubit,
              row,
              ConstellationFieldSearchRequestHit(
                id: hit.id,
                authorId: hit.authorId,
                title: hit.rootExcerpt,
                status: hit.status,
                hidden: hit.hidden,
                lastActivityAt: hit.lastActivityAt,
              ),
              isPost: true,
            ),
          ),
        );
      }
    }

    void addPerson() => unawaited(
      showConstellationAddPerson(context, cubit: cubit, initialName: query),
    );
    final onAddPerson = cubit.phantomsEnabled ? addPerson : null;
    if (widgets.isEmpty) {
      widgets.add(
        _emptyResult(
          context,
          onAddPerson: onAddPerson,
          onlyViewer:
              serverPeople.isNotEmpty &&
              serverPeople.every((hit) => hit.id == viewerId),
        ),
      );
    } else if (onAddPerson != null &&
        (nameMatchedPhantomIds.isNotEmpty ||
            serverPeople.any(
              (hit) =>
                  hit.id != viewerId &&
                  hit.reason == ConstellationFieldSearchReason.direct,
            ))) {
      widgets.add(
        TenturaTextAction(
          label: l10n.personCreateEntry,
          onPressed: onAddPerson,
        ),
      );
    }

    return [
      if (results.availability != ConstellationFieldSearchAvailability.ready)
        TenturaNotice.bar(message: l10n.constellationFieldSearchKeywordOnly),
      ...widgets,
      if (results.nextCursor != null) _nextPageControl(context),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ConstellationCubit>();
    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        if (_session.takeFocusRequest() case final row?) _restoreFocus(row);
        return ListView(
          controller: _scroll,
          padding: widget.padding.copyWith(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          children: _rows(context, cubit),
        );
      },
    );
  }
}

class _PersonSuggestion extends StatelessWidget {
  const _PersonSuggestion({
    required this.person,
    required this.profile,
    required this.privateAvatarObjectKey,
    required this.focusNode,
    required this.onTap,
  });

  final ConstellationFieldPerson person;
  final Profile? profile;
  final String? privateAvatarObjectKey;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final profile = this.profile;
    return ListTile(
      key: Key('constellation.search.person.${person.id}'),
      focusNode: focusNode,
      leading: profile == null
          ? null
          : PrivatePersonAvatar(
              objectKey: privateAvatarObjectKey,
              size: context.tt.metadataAvatarSize,
              fallback: TenturaAvatar.small(profile: profile),
            ),
      title: Text(
        profile?.shownName ?? person.name,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
    );
  }
}
