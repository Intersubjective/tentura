import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import '../entity/constellation_field.dart';
import '../entity/dashboard_friend.dart';
import '../entity/dashboard_result.dart';
import '../entity/field_dashboard.dart';
import '../port/dashboard_friends_port.dart';
import '../port/dashboard_read_port.dart';
import '../port/dashboard_results_port.dart';

/// The command covers a whole selection or Request, including unloaded rows.
/// The captured keys still apply if a refresh brings a newer selection.
typedef PendingDashboardRead = ({DashboardCommand command, Set<String> keys});

typedef DashboardRefresh = ({
  void Function() hint,
  Future<void> Function() reload,
  void Function(String) switchAccount,
  void Function() close,
});

@lazySingleton
final class FieldDashboardCase {
  const FieldDashboardCase(this._marks) : _results = null, _friends = null;

  @factoryMethod
  const FieldDashboardCase.withSections(
    this._marks,
    this._results,
    this._friends,
  );

  final DashboardReadPort _marks;

  final DashboardResultsPort? _results;
  final DashboardFriendsPort? _friends;

  Future<DashboardSlice<DashboardFriend>> fetchFriends(String? after) async =>
      await _friends?.friends(
        limit: after == null ? 3 : 20,
        continuation: after,
      ) ??
      (items: const <DashboardFriend>[], continuation: null);
  Future<DashboardSlice<DashboardFriendRequest>> fetchFriendRequests(
    String id,
    String? after,
  ) async =>
      await _friends?.requests(id, continuation: after) ??
      (items: const <DashboardFriendRequest>[], continuation: null);

  Future<DashboardSlice<DashboardResult>> fetchResults([String? after]) async =>
      await _results?.results(
        limit: after == null ? 2 : 20,
        continuation: after,
      ) ??
      (items: const <DashboardResult>[], continuation: null);
  Future<DashboardSlice<Profile>?> fetchHelpers(
    String id,
    String after,
  ) async => _results?.helpers(id, after);

  Stream<void> eventChanges(RealtimeSyncCase realtime, String viewerId) =>
      MergeStream<void>([
        realtime.changesFor(const {
          RealtimeEntityKind.beacon,
          RealtimeEntityKind.participant,
          RealtimeEntityKind.helpOffer,
          RealtimeEntityKind.constellationItem,
          RealtimeEntityKind.constellationField,
        }),
        realtime.catchUps.where((event) => event.accountId == viewerId),
      ]);

  /// Each projection owns one batch window and at most one trailing read.
  /// Explicit reloads (new Field or acknowledged write) supersede old reads.
  DashboardRefresh call<T>(
    String initialViewer,
    Future<T> Function(String) load,
    void Function(T) publish,
  ) {
    var viewer = initialViewer;
    Timer? batch;
    var generation = 0;
    var loading = false;
    var queued = false;
    var closed = false;

    void invalidate() {
      generation++;
      batch?.cancel();
      batch = null;
      loading = queued = false;
    }

    Future<void> reload() async {
      if (closed) return;
      invalidate();
      final current = generation;
      loading = true;
      try {
        final T result;
        try {
          result = await load(viewer);
        } on Object {
          // A failed silent read never replaces a confirmed projection.
          return;
        }
        if (generation == current) publish(result);
      } finally {
        if (generation == current) {
          loading = false;
          if (queued) unawaited(reload());
        }
      }
    }

    return (
      hint: () {
        if (closed) return;
        if (loading) {
          queued = true;
        } else {
          batch ??= Timer(const Duration(milliseconds: 250), reload);
        }
      },
      reload: reload,
      switchAccount: (id) {
        invalidate();
        viewer = id;
      },
      close: () {
        closed = true;
        invalidate();
      },
    );
  }

  Future<DashboardSnapshot> fetchEvents({
    String? viewerId,
    List<DashboardEntry> displayed = const [],
    String? continuation,
  }) => _marks.fetch(
    viewerId: viewerId,
    displayed: displayed,
    continuation: continuation,
  );

  Future<DashboardReceipt> apply(
    String viewerId,
    DashboardCommand command,
    String operationId,
  ) => _marks.apply(viewerId, command, operationId);

  FieldDashboard project({
    required ConstellationField? field,
    required DateTime today,
    required DateTime selectedDay,
    DashboardSnapshot? snapshot,
    Set<String> hiddenRequestIds = const {},
    DashboardFilter filter = DashboardFilter.all,
    int cardIndex = 0,
    DashboardSection<DashboardFriend> friends = const DashboardSection(),
    DashboardSection<DashboardFriendRequest> friendRequests =
        const DashboardSection(),
    Profile? selectedFriend,
    DashboardSection<DashboardResult> results = const DashboardSection(),
    List<PendingDashboardRead> pending = const [],
    bool canUndo = false,
    bool loaded = false,
  }) {
    var visible = snapshot;
    final keys = <String>{};
    final opened = <String>{};
    for (final read in pending) {
      keys.addAll(read.keys);
      switch (read.command) {
        case ReadSelection(:final selection)
            when selection == visible?.selection:
          visible = null;
        case OpenDashboardRequest(:final selection, :final beaconId)
            when selection == visible?.selection:
          opened.add(beaconId);
        default:
          break;
      }
    }
    final hidden = <String>{};
    final news = <DashboardEvent>[];
    var removed = 0;
    if (visible != null) {
      for (final event in visible.events) {
        if (hiddenRequestIds.contains(event.beaconId) ||
            keys.contains(event.key) ||
            opened.contains(event.beaconId)) {
          removed++;
          if (event.type == ConstellationFieldEventType.newRequest) {
            hidden.add(event.beaconId);
          }
        } else {
          news.add(DashboardEvent(event, visible.selection));
        }
      }
      // A displayed card can be new even if its event is on a later page.
      for (final id in opened) {
        if (visible.unreadRequestIds.contains(id) && hidden.add(id)) removed++;
      }
    }
    final authors = {
      for (final p in field?.peers ?? const <ConstellationPerson>[]) p.id: p,
    };
    final seen = <String>{};
    final entries = [
      for (final request in [
        ...?field?.requests,
        ...?field?.resolvedAnchorProjection.pinnedRequests,
      ])
        if (!hiddenRequestIds.contains(request.id) &&
            !request.isPlaceholder &&
            BeaconStatus.openFamilyValues.contains(request.status) &&
            seen.add(request.id))
          DashboardEntry(
            request: request,
            author: authors[request.authorId],
            isNew:
                visible != null &&
                visible.unreadRequestIds.contains(request.id) &&
                !hidden.contains(request.id),
          ),
    ];
    // A personal hide can precede a page response or target a closed
    // Request absent from the Field. Keep the underlying pages intact.
    DashboardSection<T> visibleSection<T>(
      DashboardSection<T> section,
      String Function(T) id,
    ) {
      if (hiddenRequestIds.isEmpty) return section;
      final items = section.items
          .where((row) => !hiddenRequestIds.contains(id(row)))
          .toList();
      if (items.length == section.items.length) return section;
      return section.update(
        items,
        loading: section.loading,
        failed: section.failed,
      );
    }

    return FieldDashboard(
      entries: entries,
      results: visibleSection(results, (r) => r.beaconId),
      friends: visibleSection(friends, (f) => f.representative.beaconId),
      friendRequests: visibleSection(friendRequests, (r) => r.beaconId),
      selectedFriend: selectedFriend,
      news: news,
      totalUnread: (visible?.totalUnread ?? 0) - removed,
      newCount: (visible?.openNew ?? 0) - hidden.length,
      canUndo: canUndo,
      capped: field?.requestsCapped ?? false,
      today: dashboardDay(today),
      selectedDay: dashboardDay(selectedDay),
      filter: filter,
      cardIndex: cardIndex.clamp(0, (entries.length - 1).clamp(0, 4)),
      ready: loaded,
    );
  }
}
