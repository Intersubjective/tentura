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
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/semantics_free_tooltip.dart';

import '../../domain/constellation_people.dart';
import '../../domain/entity/constellation_field_search_result.dart';
import '../bloc/constellation_cubit.dart';
import '../util/field_search_edit_shortcuts.dart';

/// Most people a name search lists at once; typing narrows it further.
const kConstellationPersonSearchLimit = 200;

const _fieldSearchDebounce = Duration(milliseconds: 300);
const _fieldSearchMinLength = 2;

/// The page after the ones on screen.
enum _NextPage { idle, loading, failed }

/// In-flight / resolved field search state for the open [SearchAnchor] view.
/// [SearchAnchor] only re-invokes [SearchAnchor.suggestionsBuilder] when the
/// query text changes, so completion must notify this listenable.
class _FieldSearchViewState extends ChangeNotifier {
  String? inFlightQuery;
  String? resolvedQuery;
  ConstellationFieldSearchResult resolvedResults =
      emptyConstellationFieldSearchResult;
  Object? searchError;
  _NextPage nextPage = _NextPage.idle;

  void reset() {
    inFlightQuery = null;
    resolvedQuery = null;
    resolvedResults = emptyConstellationFieldSearchResult;
    searchError = null;
    nextPage = _NextPage.idle;
    notifyListeners();
  }

  void beginQuery(String query) {
    inFlightQuery = query;
    nextPage = _NextPage.idle;
    notifyListeners();
  }

  void beginPage() {
    nextPage = _NextPage.loading;
    notifyListeners();
  }

  void failPage() {
    nextPage = _NextPage.failed;
    notifyListeners();
  }

  void completePage(ConstellationFieldSearchResult page) =>
      completeSuccess(resolvedQuery!, resolvedResults.followedBy(page));

  void completeSuccess(String query, ConstellationFieldSearchResult results) {
    resolvedQuery = query;
    inFlightQuery = null;
    resolvedResults = results;
    searchError = null;
    nextPage = _NextPage.idle;
    notifyListeners();
  }

  void completeError(String query, Object error) {
    resolvedQuery = query;
    inFlightQuery = null;
    resolvedResults = emptyConstellationFieldSearchResult;
    searchError = error;
    nextPage = _NextPage.idle;
    notifyListeners();
  }
}

/// Field search (#255): people, Requests and Posts via `fieldSearch`, with
/// local people matching as an offline fallback (#253).
class ConstellationPersonSearchButton extends StatefulWidget {
  const ConstellationPersonSearchButton({this.anchorBuilder, super.key});

  /// While arranging, More is the anchor instead of a separate search button.
  final IconButton Function(VoidCallback open, FocusNode focus)? anchorBuilder;

  @override
  State<ConstellationPersonSearchButton> createState() =>
      _ConstellationPersonSearchButtonState();
}

class _ConstellationPersonSearchButtonState
    extends State<ConstellationPersonSearchButton> {
  Timer? _debounce;
  int _searchGeneration = 0;
  StreamSubscription<void>? _invalidations;
  final _viewState = _FieldSearchViewState();
  final _controller = SearchController();
  final _opener = FocusNode();
  var _query = '';

  KeyEventResult _searchShortcut(KeyEvent event) =>
      handleFieldSearchEditShortcut(event, _controller);

  @override
  void dispose() {
    _debounce?.cancel();
    unawaited(_invalidations?.cancel());
    if (kIsWeb) {
      FocusManager.instance.removeEarlyKeyEventHandler(_searchShortcut);
    }
    _opener.dispose();
    _controller.dispose();
    _viewState.dispose();
    super.dispose();
  }

  void _onSearchQueryTextChanged() {
    final query = _controller.value.committedSearchText?.trim();
    if (query == null || query == _query) return;
    _query = query;
    _scheduleSearch(context.read<ConstellationCubit>(), query);
  }

  void _resetSearchSession() {
    _debounce?.cancel();
    _debounce = null;
    _searchGeneration++;
    unawaited(_invalidations?.cancel());
    _invalidations = null;
    _query = '';
    _controller.removeListener(_onSearchQueryTextChanged);
    _viewState.reset();
  }

  void _scheduleSearch(ConstellationCubit cubit, String query) {
    _debounce?.cancel();
    final generation = ++_searchGeneration;
    if (cubit.fieldSearchCase == null || query.length < _fieldSearchMinLength) {
      _viewState.reset();
      return;
    }
    _viewState.beginQuery(query);
    _debounce = Timer(
      _fieldSearchDebounce,
      () => _runSearch(cubit, query, generation),
    );
  }

  Future<void> _runSearch(
    ConstellationCubit cubit,
    String query,
    int generation,
  ) async {
    try {
      final page = await cubit.searchField(query);
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      _viewState.completeSuccess(
        query,
        emptyConstellationFieldSearchResult.followedBy(page),
      );
    } on Object catch (error) {
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      _viewState.completeError(query, error);
    }
  }

  /// Runs the current query again from its start. The rows stay until the
  /// answer, which replaces them all; a failure leaves none of them.
  void _restartSearch(ConstellationCubit cubit) {
    if (cubit.fieldSearchCase == null ||
        _query.length < _fieldSearchMinLength) {
      return;
    }
    _debounce?.cancel();
    _viewState.beginPage();
    unawaited(_runSearch(cubit, _query, ++_searchGeneration));
  }

  Future<void> _loadNextPage(ConstellationCubit cubit) async {
    final query = _viewState.resolvedQuery;
    final cursor = _viewState.resolvedResults.nextCursor;
    if (query == null ||
        cursor == null ||
        _viewState.nextPage == _NextPage.loading) {
      return;
    }
    final generation = _searchGeneration;
    _viewState.beginPage();
    try {
      final page = await cubit.searchField(query, cursor: cursor);
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      _viewState.completePage(page);
    } on ConstellationFieldSearchStaleException {
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      _restartSearch(cubit);
    } on Object {
      if (!mounted || generation != _searchGeneration) {
        return;
      }
      _viewState.failPage();
    }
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
    required ConstellationFieldSearchReason reason,
  }) {
    final parts = <String>[
      if (reason == ConstellationFieldSearchReason.semantic)
        l10n.constellationFieldSearchRelated,
      _personLabel(cubit, authorId),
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
    child: TenturaSectionHeader(label: label),
  );

  /// The words that explain a person hit, and who wrote them.
  Widget _quote(
    BuildContext context,
    ConstellationFieldSearchPersonHit hit,
    ConstellationFieldSearchQuote quote, {
    required String name,
  }) {
    final tt = context.tt;
    final style = TenturaText.body(tt.text);
    final matched = style.copyWith(fontWeight: FontWeight.w700);
    final spans = <TextSpan>[];
    var end = 0;
    for (final range in quote.highlights) {
      spans
        ..add(TextSpan(text: quote.text.substring(end, range.start)))
        ..add(
          TextSpan(
            text: quote.text.substring(range.start, range.end),
            style: matched,
          ),
        );
      end = range.end;
    }
    spans.add(TextSpan(text: quote.text.substring(end)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(TextSpan(children: spans), style: style),
        Text(
          hit.isSelfDescription
              ? L10n.of(context)!.profileStatementSelfDescription(name)
              : quote.authorName,
          style: TenturaText.meta(tt.textMuted),
        ),
      ],
    );
  }

  Widget _emptyResult(
    BuildContext context,
    SearchController controller, {
    required bool onlyViewer,
  }) {
    final l10n = L10n.of(context)!;
    final (title, body) = switch (_viewState.resolvedResults.emptyReason) {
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
    final canInvite =
        !onlyViewer &&
        _viewState.resolvedResults.emptyReason ==
            ConstellationFieldSearchEmptyReason.noVisiblePeople;
    return TenturaEmptyState(
      key: const Key('constellation.field_search.empty'),
      icon: Icons.search_off,
      title: title,
      body: body,
      inline: true,
      actionLabel: canInvite ? l10n.constellationFieldSearchInvite : null,
      onAction: canInvite
          ? () {
              controller.closeView(null);
              unawaited(GetIt.I<AppNavigator>().openInvitations());
            }
          : null,
    );
  }

  Widget _nextPageControl(BuildContext context, ConstellationCubit cubit) {
    final l10n = L10n.of(context)!;
    void load() => unawaited(_loadNextPage(cubit));
    return switch (_viewState.nextPage) {
      _NextPage.loading => _progress(context),
      _NextPage.failed => TenturaNotice.bar(
        message: l10n.constellationFieldSearchMoreFailed,
        actionLabel: l10n.constellationFieldSearchShowMore,
        onAction: load,
      ),
      _NextPage.idle => Center(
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
    SearchController controller,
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
        _progress(context),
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
            subtitle: switch (hit.quote) {
              null => null,
              final quote => _quote(context, hit, quote, name: name),
            },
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

    if (closestOnly) {
      widgets.add(
        TenturaNotice.bar(message: l10n.constellationFieldSearchWeakHint),
      );
    }

    widgets.addAll(phantomSuggestions);

    if (_viewState.resolvedResults.requests.isNotEmpty) {
      widgets.add(
        _groupHeader(l10n.constellationFieldSearchRequests),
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
                reason: hit.reason,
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
        _groupHeader(l10n.constellationFieldSearchPosts),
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
                reason: hit.reason,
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
      widgets.add(
        _emptyResult(
          context,
          controller,
          onlyViewer:
              serverPeople.isNotEmpty &&
              serverPeople.every((hit) => hit.id == viewerId),
        ),
      );
    }

    return [
      if (results.availability != ConstellationFieldSearchAvailability.ready)
        TenturaNotice.bar(message: l10n.constellationFieldSearchKeywordOnly),
      ...widgets,
      if (results.nextCursor != null) _nextPageControl(context, cubit),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context)!;
    final tt = context.tt;
    final cubit = context.read<ConstellationCubit>();
    final more = widget.anchorBuilder?.call(_controller.openView, _opener);
    // SearchAnchor adds its own tap gesture. Expose just the button's action
    // so an assistive tap on More also opens the menu, not search directly.
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      onTap: more?.onPressed ?? _controller.openView,
      label: more == null
          ? l10n.constellationSearchPeople
          : MaterialLocalizations.of(context).moreButtonTooltip,
      child: SearchAnchor(
        key: TestIds.key(TestIds.constellationFieldSearch),
        searchController: _controller,
        viewHintText: l10n.constellationFieldSearchHint,
        viewOnOpen: () {
          if (kIsWeb) {
            FocusManager.instance.addEarlyKeyEventHandler(_searchShortcut);
          }
          _controller.clear();
          _controller.addListener(_onSearchQueryTextChanged);
          _invalidations = cubit.fieldSearchInvalidations.listen(
            (_) => _restartSearch(cubit),
          );
        },
        viewOnClose: () {
          if (kIsWeb) {
            FocusManager.instance.removeEarlyKeyEventHandler(_searchShortcut);
          }
          _resetSearchSession();
          // SearchAnchor unfocuses its route in a post-frame callback on pop.
          unawaited(
            WidgetsBinding.instance.endOfFrame.then((_) {
              if (mounted) _opener.requestFocus();
            }),
          );
        },
        viewTrailing: [
          ValueListenableBuilder(
            valueListenable: _controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).clearButtonTooltip,
                    onPressed: () {
                      _controller.clear();
                      cubit.clearFieldSearchBeaconPick();
                    },
                  ),
          ),
        ],
        builder: (context, controller) =>
            more ??
            SemanticsFreeTooltip(
              message: l10n.constellationSearchPeople,
              child: IconButton(
                key: const Key('constellation.app_bar.search'),
                focusNode: _opener,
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
            controller.value.committedSearchText?.trim() ?? _query,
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
