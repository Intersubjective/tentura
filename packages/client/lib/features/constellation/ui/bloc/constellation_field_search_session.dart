import 'dart:async';
import 'dart:ui' show Offset;

import '../../domain/entity/constellation_field_search_result.dart';
import 'constellation_cubit.dart';

const _fieldSearchDebounce = Duration(milliseconds: 300);

/// The shortest query the server is asked for.
const kFieldSearchMinLength = 2;

/// The page after the ones on screen.
enum FieldSearchNextPage { idle, loading, failed }

/// One search on the Field, whichever view shows it: the query, its answer and
/// the result being previewed. It outlives the widgets, so the results come
/// back as they were after a preview or a resize.
class ConstellationFieldSearchSession extends ChangeNotifier {
  ConstellationFieldSearchSession(this._field);

  final ConstellationCubit _field;

  Timer? _debounce;
  int _generation = 0;
  StreamSubscription<void>? _invalidations;
  StreamSubscription<void>? _selections;

  bool _isOpen = false;
  String _query = '';
  String? _resolvedQuery;
  ConstellationFieldSearchResult _results = emptyConstellationFieldSearchResult;
  Object? _error;
  FieldSearchNextPage _nextPage = FieldSearchNextPage.idle;
  ({String row, String id})? _picked;
  String? _focusRequest;
  ({double scale, Offset centre})? _resultsCamera;

  bool get isOpen => _isOpen;
  String get query => _query;
  bool get isResolved => _resolvedQuery == _query;
  ConstellationFieldSearchResult get results => _results;
  Object? get error => _error;
  FieldSearchNextPage get nextPage => _nextPage;

  /// How far the results are scrolled.
  double scrollOffset = 0;

  /// The open preview was opened from a result.
  bool get isPreviewing => switch (_picked) {
    final picked? => _isSelected(picked.id) && _field.state.hasContextPanel,
    null => false,
  };

  bool get _canAsk =>
      _field.fieldSearchCase != null && _query.length >= kFieldSearchMinLength;

  /// Starts an empty search.
  void open() {
    _reset();
    if (!_isOpen) {
      _isOpen = true;
      _invalidations = _field.fieldSearchInvalidations.listen((_) => _ask());
      _selections = _field.stream.listen((_) => _syncPick());
    }
    notifyListeners();
  }

  void close() {
    if (!_isOpen) return;
    _stopListening();
    _reset();
    _isOpen = false;
    notifyListeners();
    _field.endFieldSearch();
  }

  /// Steps back once: from a preview to the results, then out of the search.
  bool back() {
    if (!_isOpen) return false;
    if (_field.state.hasContextPanel) {
      _field.clearInspection();
    } else {
      close();
    }
    return true;
  }

  void search(String text) {
    final query = text.trim();
    if (query == _query) return;
    _reset();
    _query = query;
    if (_canAsk) {
      final generation = _generation;
      _debounce = Timer(_fieldSearchDebounce, () => _run(generation));
    }
    notifyListeners();
  }

  Future<void> loadNextPage() async {
    final cursor = _results.nextCursor;
    if (!isResolved ||
        cursor == null ||
        _nextPage == FieldSearchNextPage.loading) {
      return;
    }
    final generation = _generation;
    _nextPage = FieldSearchNextPage.loading;
    notifyListeners();
    try {
      final page = await _field.searchField(_query, cursor: cursor);
      if (generation != _generation) return;
      _resolve(_results.followedBy(page));
    } on ConstellationFieldSearchStaleException {
      if (generation == _generation) _ask();
    } on Object {
      if (generation != _generation) return;
      _nextPage = FieldSearchNextPage.failed;
      notifyListeners();
    }
  }

  /// Opens the preview of [id] with [select] and remembers its [row].
  void pick({
    required String row,
    required String id,
    required VoidCallback select,
    bool preserveCamera = false,
  }) {
    // Person previews return to the search viewpoint. Locating a Request
    // or Post instead establishes a new map position, even after Back.
    final graph = _field.graphController;
    final viewport = graph.viewportSize;
    if (!preserveCamera) {
      _resultsCamera = null;
    } else if (viewport != null) {
      _resultsCamera ??= (
        scale: graph.cameraScale,
        centre: graph.viewportLocalToScene(viewport.center(Offset.zero)),
      );
    }
    _picked = (row: row, id: id);
    _focusRequest = null;
    select();
    notifyListeners();
  }

  /// The row that takes the keyboard now that its preview is closed.
  String? takeFocusRequest() {
    final row = _focusRequest;
    _focusRequest = null;
    return row;
  }

  /// A confirmed person write must refresh an open search even when the
  /// re-read returns the same Field snapshot. If the read already caused an
  /// invalidation (or the user changed searches), leave the newer query alone.
  Future<void> refreshAfterFieldRead(Future<void> Function() read) async {
    final generation = _generation;
    await read();
    if (_isOpen && generation == _generation) _ask();
  }

  /// Asks the current query again from its start. The rows stay until the
  /// answer, which replaces them all; a failure leaves none of them.
  void _ask() {
    if (!_canAsk) return;
    _debounce?.cancel();
    _nextPage = FieldSearchNextPage.loading;
    notifyListeners();
    unawaited(_run(++_generation));
  }

  Future<void> _run(int generation) async {
    try {
      final page = await _field.searchField(_query);
      if (generation != _generation) return;
      _resolve(emptyConstellationFieldSearchResult.followedBy(page));
    } on Object catch (error) {
      if (generation != _generation) return;
      _resolve(emptyConstellationFieldSearchResult, error: error);
    }
  }

  void _resolve(ConstellationFieldSearchResult results, {Object? error}) {
    _resolvedQuery = _query;
    _results = results;
    _error = error;
    _nextPage = FieldSearchNextPage.idle;
    notifyListeners();
  }

  bool _isSelected(String id) =>
      id == _field.state.selectedPersonId ||
      id == _field.state.selectedRequestId ||
      id == _field.state.selectedPhantomId;

  /// Resume after the results have laid out: a preview can both centre
  /// the map on a person and change the size of its viewport.
  void restoreResultsCamera() {
    final camera = _resultsCamera;
    if (camera == null || _picked != null) return;
    _resultsCamera = null;
    final graph = _field.graphController;
    graph
      ..zoomBy(camera.scale / graph.cameraScale)
      ..jumpToPosition(camera.centre);
  }

  void _syncPick() {
    final picked = _picked;
    if (picked == null || _isSelected(picked.id)) return;
    _picked = null;
    if (!_field.state.hasContextPanel) _focusRequest = picked.row;
    notifyListeners();
  }

  void _reset() {
    _debounce?.cancel();
    _generation++;
    _query = '';
    _resolvedQuery = null;
    _results = emptyConstellationFieldSearchResult;
    _error = null;
    _nextPage = FieldSearchNextPage.idle;
    _picked = null;
    _focusRequest = null;
    _resultsCamera = null;
    scrollOffset = 0;
  }

  void _stopListening() {
    unawaited(_invalidations?.cancel());
    unawaited(_selections?.cancel());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _generation++;
    _stopListening();
    super.dispose();
  }
}
