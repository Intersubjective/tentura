import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/ui/widget/private_person_avatar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';

import '../../domain/constellation_people.dart';
import '../../domain/entity/constellation_field_search_result.dart';
import '../bloc/constellation_cubit.dart';

/// Most people a name search lists at once; typing narrows it further.
const kConstellationPersonSearchLimit = 200;

const _fieldSearchDebounce = Duration(milliseconds: 300);
const _fieldSearchMinLength = 2;

/// In-flight / resolved field search state for the open [SearchAnchor] view.
/// [SearchAnchor] only re-invokes [SearchAnchor.suggestionsBuilder] when the
/// query text changes, so completion must notify this listenable.
class _FieldSearchViewState extends ChangeNotifier {
  String? inFlightQuery;
  String? resolvedQuery;
  ConstellationFieldSearchResult resolvedResults =
      emptyConstellationFieldSearchResult;
  Object? searchError;

  void reset() {
    inFlightQuery = null;
    resolvedQuery = null;
    resolvedResults = emptyConstellationFieldSearchResult;
    searchError = null;
    notifyListeners();
  }

  void beginQuery(String query) {
    inFlightQuery = query;
    notifyListeners();
  }

  void clearBelowMinLength() {
    inFlightQuery = null;
    resolvedQuery = null;
    resolvedResults = emptyConstellationFieldSearchResult;
    searchError = null;
    notifyListeners();
  }

  void completeSuccess(String query, ConstellationFieldSearchResult results) {
    resolvedQuery = query;
    inFlightQuery = null;
    resolvedResults = results;
    searchError = null;
    notifyListeners();
  }

  void completeError(String query, Object error) {
    resolvedQuery = query;
    inFlightQuery = null;
    resolvedResults = emptyConstellationFieldSearchResult;
    searchError = error;
    notifyListeners();
  }
}

/// Field search (#255): people, Requests and Posts via `fieldSearch`, with
/// local people matching as an offline fallback (#253).
class ConstellationPersonSearchButton extends StatefulWidget {
  const ConstellationPersonSearchButton({super.key});

  @override
  State<ConstellationPersonSearchButton> createState() =>
      _ConstellationPersonSearchButtonState();
}

class _ConstellationPersonSearchButtonState
    extends State<ConstellationPersonSearchButton> {
  Timer? _debounce;
  int _searchSession = 0;
  final _viewState = _FieldSearchViewState();
  final _controller = SearchController();
  SearchController? _searchTextController;
  ConstellationCubit? _searchCubit;
  var _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _detachSearchTextListener();
    _controller.dispose();
    _viewState.dispose();
    super.dispose();
  }

  void _detachSearchTextListener() {
    _searchTextController?.removeListener(_onSearchQueryTextChanged);
    _searchTextController = null;
    _searchCubit = null;
  }

  void _onSearchQueryTextChanged() {
    final cubit = _searchCubit;
    final controller = _searchTextController;
    if (cubit == null || controller == null) {
      return;
    }
    final query = controller.value.committedSearchText?.trim();
    if (query == null || query == _query) return;
    _query = query;
    _scheduleSearch(cubit, query);
  }

  void _attachSearchTextListener(
    SearchController controller,
    ConstellationCubit cubit,
  ) {
    if (identical(_searchTextController, controller) &&
        identical(_searchCubit, cubit)) {
      return;
    }
    _detachSearchTextListener();
    _searchTextController = controller;
    _searchCubit = cubit;
    controller.addListener(_onSearchQueryTextChanged);
    _onSearchQueryTextChanged();
  }

  void _resetSearchSession() {
    _debounce?.cancel();
    _debounce = null;
    _searchSession++;
    _query = '';
    _detachSearchTextListener();
    if (!mounted) {
      _viewState.reset();
      return;
    }
    _viewState.reset();
  }

  void _scheduleSearch(ConstellationCubit cubit, String query) {
    _debounce?.cancel();
    if (cubit.fieldSearchCase == null || query.length < _fieldSearchMinLength) {
      _viewState.clearBelowMinLength();
      return;
    }
    final session = _searchSession;
    _viewState.beginQuery(query);
    _debounce = Timer(_fieldSearchDebounce, () async {
      try {
        final results = await cubit.searchField(query);
        if (!mounted ||
            session != _searchSession ||
            _viewState.inFlightQuery != query) {
          return;
        }
        _viewState.completeSuccess(query, results);
      } on Object catch (error) {
        if (!mounted ||
            session != _searchSession ||
            _viewState.inFlightQuery != query) {
          return;
        }
        _viewState.completeError(query, error);
      }
    });
  }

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

  EdgeInsets _cameraInsets(BuildContext context, ConstellationCubit cubit) =>
      cubit.fieldCameraViewportInsets(context, contextPanelVisible: true);

  void _pickPerson(BuildContext context, ConstellationCubit cubit, String id) {
    cubit.pickFieldSearchPerson(id, insets: _cameraInsets(context, cubit));
  }

  void _pickRequest(
    BuildContext context,
    ConstellationCubit cubit,
    ConstellationFieldSearchRequestHit hit,
  ) {
    cubit.pickFieldSearchBeacon(
      hit: hit,
      insets: _cameraInsets(context, cubit),
      isPost: false,
    );
  }

  void _pickPost(
    BuildContext context,
    ConstellationCubit cubit,
    ConstellationFieldSearchPostHit hit,
  ) {
    cubit.pickFieldSearchBeacon(
      hit: ConstellationFieldSearchRequestHit(
        id: hit.id,
        authorId: hit.authorId,
        title: hit.rootExcerpt,
        status: hit.status,
        hidden: hit.hidden,
        lastActivityAt: hit.lastActivityAt,
      ),
      insets: _cameraInsets(context, cubit),
      isPost: true,
    );
  }

  String _personLabel(
    ConstellationCubit cubit,
    String personId, {
    String? fallback,
  }) {
    final profile = cubit.profileForPersonId(personId);
    if (profile != null) {
      return profile.shownName;
    }
    final person = cubit.fieldPersonById(personId);
    return person?.displayName ?? fallback ?? personId;
  }

  String _beaconSubtitle(
    L10n l10n,
    ConstellationCubit cubit, {
    required String authorId,
    required DateTime lastActivityAt,
    required int status,
    required bool hidden,
  }) {
    final parts = <String>[_personLabel(cubit, authorId)];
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

  Iterable<Widget> _localPeopleSuggestions(
    BuildContext context,
    ConstellationCubit cubit,
    SearchController controller,
    List<ConstellationFieldPerson> matches, {
    bool grouped = false,
  }) sync* {
    final l10n = L10n.of(context)!;
    if (matches.isEmpty) {
      yield ListTile(
        key: const Key('constellation.search.no_match'),
        title: Text(l10n.constellationFieldSearchEmpty),
      );
      return;
    }
    if (grouped) {
      yield Semantics(
        container: true,
        header: true,
        label: l10n.constellationFieldSearchPeople,
        child: TenturaSectionHeader(label: l10n.constellationFieldSearchPeople),
      );
    }
    for (final person in matches.take(kConstellationPersonSearchLimit)) {
      yield _PersonSuggestion(
        person: person,
        profile: cubit.profileForPersonId(person.id),
        privateAvatarObjectKey: cubit.privateAvatarObjectKeyForPerson(
          person.id,
        ),
        onTap: () {
          controller.closeView(null);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            _pickPerson(context, cubit, person.id);
          });
        },
      );
    }
  }

  List<Widget> _fieldSearchSuggestionRows(
    BuildContext context,
    ConstellationCubit cubit,
    SearchController controller,
    String query,
  ) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final viewerId = cubit.viewerId;
    final results = _viewState.resolvedResults;
    final noteSubjects = _viewState.resolvedQuery == query
        ? results.noteSubjects
        : const <PersonNoteSubject>[];
    final notePhantomIds = {
      for (final subject in noteSubjects)
        if (subject case PhantomNoteSubject(:final id)) id,
    };

    final phantomSuggestions = [
      for (final phantom
          in cubit.shownField?.mapPlaceholders ?? const <MapPlaceholder>[])
        if (constellationNameMatches(phantom.displayName, query) ||
            notePhantomIds.contains(phantom.id))
          ListTile(
            key: Key('constellation.field_search.phantom.${phantom.id}'),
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
            onTap: () {
              controller.closeView(null);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                cubit.focusPhantom(
                  phantom.id,
                  insets: cubit.fieldCameraViewportInsets(
                    context,
                    contextPanelVisible: false,
                  ),
                );
              });
            },
          ),
    ];

    if (cubit.fieldSearchCase == null) {
      final localPeople = _localPeopleMatches(cubit, query, viewerId: viewerId);
      return [
        if (localPeople.isNotEmpty || phantomSuggestions.isEmpty)
          ..._localPeopleSuggestions(context, cubit, controller, localPeople),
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

    if (query.length < _fieldSearchMinLength) {
      return [
        ListTile(
          key: const Key('constellation.field_search.short_query'),
          title: Text(l10n.constellationFieldSearchMinChars),
        ),
      ];
    }

    if (_viewState.inFlightQuery == query ||
        _viewState.resolvedQuery != query) {
      return [
        Padding(
          padding: EdgeInsets.symmetric(vertical: tt.rowGap),
          child: const Center(child: TenturaCircularProgress()),
        ),
      ];
    }

    final useOfflinePeople =
        _viewState.searchError != null || cubit.fieldSearchCase == null;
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
      if (_viewState.searchError != null) {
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
            controller,
            localPeople,
            grouped: true,
          ),
        );
      }
      return [...widgets, ...phantomSuggestions];
    }

    if (serverPeopleFiltered.isNotEmpty) {
      widgets.add(
        Semantics(
          container: true,
          header: true,
          label: l10n.constellationFieldSearchPeople,
          child: TenturaSectionHeader(
            label: l10n.constellationFieldSearchPeople,
          ),
        ),
      );
      for (final hit in serverPeopleFiltered) {
        final name = _personLabel(
          cubit,
          hit.id,
          fallback: hit.displayName ?? hit.handle,
        );
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.person.${hit.id}'),
            leading: PrivatePersonAvatar.phantom(
              objectKey: cubit.privateAvatarObjectKeyForPerson(hit.id),
              size: tt.metadataAvatarSize,
              displayName: name,
            ),
            title: Text(name, overflow: TextOverflow.ellipsis),
            onTap: () {
              controller.closeView(null);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                _pickPerson(context, cubit, hit.id);
              });
            },
          ),
        );
      }
    }

    widgets.addAll(phantomSuggestions);

    if (_viewState.resolvedResults.requests.isNotEmpty) {
      widgets.add(
        Semantics(
          container: true,
          header: true,
          label: l10n.constellationFieldSearchRequests,
          child: TenturaSectionHeader(
            label: l10n.constellationFieldSearchRequests,
          ),
        ),
      );
      for (final hit in _viewState.resolvedResults.requests) {
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.request.${hit.id}'),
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
              ),
            ),
            onTap: () {
              controller.closeView(null);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                _pickRequest(context, cubit, hit);
              });
            },
          ),
        );
      }
    }

    if (_viewState.resolvedResults.posts.isNotEmpty) {
      widgets.add(
        Semantics(
          container: true,
          header: true,
          label: l10n.constellationFieldSearchPosts,
          child: TenturaSectionHeader(
            label: l10n.constellationFieldSearchPosts,
          ),
        ),
      );
      for (final hit in _viewState.resolvedResults.posts) {
        widgets.add(
          ListTile(
            key: Key('constellation.field_search.post.${hit.id}'),
            leading: Icon(Icons.article_outlined, size: tt.iconSize),
            title: Text(hit.rootExcerpt, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              _beaconSubtitle(
                l10n,
                cubit,
                authorId: hit.authorId,
                lastActivityAt: hit.lastActivityAt,
                status: hit.status,
                hidden: hit.hidden,
              ),
            ),
            onTap: () {
              controller.closeView(null);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!context.mounted) return;
                _pickPost(context, cubit, hit);
              });
            },
          ),
        );
      }
    }

    if (widgets.isEmpty) {
      final onlyViewer =
          serverPeople.isNotEmpty &&
          serverPeople.every((hit) => hit.id == viewerId);
      widgets.add(
        ListTile(
          key: const Key('constellation.field_search.empty'),
          title: Text(
            onlyViewer
                ? l10n.constellationFieldSearchSelfOnly
                : l10n.constellationFieldSearchEmpty,
          ),
        ),
      );
    }

    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ConstellationCubit>();
    return SearchAnchor(
      key: TestIds.key(TestIds.constellationFieldSearch),
      searchController: _controller,
      viewHintText: l10n.constellationFieldSearchHint,
      viewOnOpen: () {
        _resetSearchSession();
        _attachSearchTextListener(_controller, cubit);
      },
      viewOnClose: _resetSearchSession,
      viewTrailing: [
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                  onPressed: () {
                    _controller.clear();
                    cubit.clearFieldSearchBeaconPick();
                  },
                ),
        ),
      ],
      builder: (context, controller) => SemanticsFreeTooltip(
        message: l10n.constellationSearchPeople,
        child: IconButton(
          key: const Key('constellation.app_bar.search'),
          icon: Icon(
            Icons.person_search_outlined,
            color: tt.icon,
            semanticLabel: l10n.constellationSearchPeople,
          ),
          constraints: BoxConstraints(
            minWidth: tt.buttonHeight,
            minHeight: tt.buttonHeight,
          ),
          onPressed: controller.openView,
        ),
      ),
      // SearchAnchor refreshes on text changes only. Keep the rows lazy so
      // the same list can refresh on a commit with unchanged text, too.
      suggestionsBuilder: (viewContext, controller) sync* {
        yield* _fieldSearchSuggestionRows(
          viewContext,
          cubit,
          controller,
          identical(controller, _searchTextController)
              ? _query
              : controller.value.committedSearchText?.trim() ?? '',
        );
      },
      viewBuilder: (suggestions) => ListenableBuilder(
        listenable: _viewState,
        builder: (context, _) => MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: ListView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            shrinkWrap: SearchViewTheme.of(context).shrinkWrap ?? false,
            children: suggestions.toList(),
          ),
        ),
      ),
    );
  }
}

class _PersonSuggestion extends StatelessWidget {
  const _PersonSuggestion({
    required this.person,
    required this.profile,
    required this.privateAvatarObjectKey,
    required this.onTap,
  });

  final ConstellationFieldPerson person;
  final Profile? profile;
  final String? privateAvatarObjectKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final profile = this.profile;
    return ListTile(
      key: Key('constellation.search.person.${person.id}'),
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
