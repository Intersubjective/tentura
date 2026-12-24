import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';

import '../entity/people_tags_entities.dart';
import '../port/people_tags_repository_port.dart';

/// The one owner of the viewer's private people tags: the tag list and the
/// membership index (`tagId → person ids`), the single source of own tags on
/// every surface.
@singleton
final class PeopleTagsCase extends UseCaseBase {
  PeopleTagsCase(
    this._repository,
    this._realtimeSyncCase, {
    required super.env,
    required super.logger,
  }) {
    _subscription = _realtimeSyncCase
        .changesFor(const {RealtimeEntityKind.personTag})
        .listen(_onChange);
  }

  final PeopleTagsRepositoryPort _repository;
  final RealtimeSyncCase _realtimeSyncCase;

  static const _debounce = Duration(milliseconds: 300);
  static const _applyAttempts = 2;

  late final StreamSubscription<RealtimeEntityChange> _subscription;
  StreamSubscription<String>? _accountSubscription;
  final _changes = StreamController<void>.broadcast();
  final _members = <String, Set<String>>{};
  final _inherited = <String, Map<String, String?>>{};
  final _uuid = const Uuid();

  List<PersonTag> _tags = const [];
  List<PersonAutoTag> _autoTags = const [];
  PersonTagSuggestionState? _suggestionState;
  BigInt? _lastRevision;
  Timer? _timer;
  Future<void>? _initialLoad;
  bool _loaded = false;
  bool _requested = false;
  String? _accountId;
  int _accountGeneration = 0;

  /// Fires after every change of the tags or the membership index.
  Stream<void> get changes => _changes.stream;

  Stream<void> get reconnects => _realtimeSyncCase.catchUps
      .where((event) => event.isReconnect)
      .map((_) {});

  /// Whether the own-tag snapshot has been loaded for the current account.
  bool get hasLoaded => _loaded;

  /// Own tags in `ord` order.
  List<PersonTag> get tags => _tags;

  /// Automatic tags with their counts and filter switches.
  List<PersonAutoTag> get autoTags => _autoTags;

  /// Ids of the people in own tag [tagId].
  Set<String> peopleInTag(String tagId) => {...?_members[tagId]};

  /// Ids of everyone who is in at least one own tag.
  Set<String> get taggedIds => {for (final p in _members.values) ...p};

  /// Ids of the own tags [personId] is in.
  Set<String> tagsOfPerson(String personId) => {
    for (final e in _members.entries)
      if (e.value.contains(personId)) e.key,
  };

  /// Inviter id when [personId] inherited own tag [tagId]; null when they did
  /// not, or when the invite record is gone.
  String? inheritedFrom(String tagId, String personId) {
    final tag = _inherited[tagId];
    if (tag == null || !tag.containsKey(personId)) return null;
    return tag[personId];
  }

  /// Whether [personId] carries the «set automatically» marker on [tagId].
  bool isInheritedMember(String tagId, String personId) =>
      _inherited[tagId]?.containsKey(personId) ?? false;

  /// Puts the inherited marker back after undoing a remove (local until reload).
  void restoreInheritedMarker({
    required String tagId,
    required String personId,
    required String inviterId,
  }) {
    if (!(_members[tagId]?.contains(personId) ?? false)) return;
    _putInherited(tagId, personId, inviterId);
    _emit();
  }

  /// The automatic tags [personId] carries, as the server derives them.
  Future<List<PersonAutoTagOf>> autoTagsOf(String personId) async =>
      (await _repository.personTagsOf(personId)).auto;

  /// Loads the shared snapshot once, coalescing simultaneous consumers.
  /// A failed read is retryable by the next consumer.
  Future<void> ensureLoaded() {
    _requested = true;
    if (_loaded) return Future.value();
    final pending = _initialLoad;
    if (pending != null) return pending;
    final future = load();
    _initialLoad = future;
    return future.whenComplete(() {
      if (identical(_initialLoad, future)) _initialLoad = null;
    });
  }

  Future<void> load() async {
    final generation = _accountGeneration;
    final tagsFuture = _repository.personTags();
    final membershipsFuture = _repository.personTagMemberships();
    await Future.wait([tagsFuture, membershipsFuture]);
    final tags = await tagsFuture;
    final memberships = await membershipsFuture;
    if (generation != _accountGeneration) return;
    _tags = [...tags]..sort((a, b) => a.ord.compareTo(b.ord));
    _members
      ..clear()
      ..addEntries([
        for (final m in memberships) MapEntry(m.tagId, {...m.personIds}),
      ]);
    _reloadInherited(memberships);
    _loaded = true;
    _emit();
  }

  Future<void> loadAutoTags() async {
    _autoTags = await _repository.personAutoTags();
    _emit();
  }

  /// Whether [loadSuggestionState] has delivered a value yet.
  bool get suggestionsLoaded => _suggestionState != null;

  /// Whether the server currently allows "Tag them?" suggestions; false until
  /// [loadSuggestionState] ran.
  bool get suggestionsEnabled => !(_suggestionState?.disabled ?? true);

  /// Reads whether the viewer turned the suggestions off.
  Future<void> loadSuggestionState() async {
    _suggestionState = await _repository.personTagSuggestionState();
    _emit();
  }

  /// Ids of the people in the automatic tag [kind].
  Future<List<String>> autoTagMembers(int kind) =>
      _repository.personAutoTagMembers(kind);

  /// Moves own tag [id] to the 1-based position [ord]; the server closes up
  /// the rest, so the list is reloaded.
  Future<void> moveTag({required String id, required int ord}) async {
    await _repository.personTagUpdate(
      id: id,
      ord: ord,
      clientOpId: _uuid.v4(),
    );
    await load();
  }

  /// Deletes own tag [id]; the snapshot feeds [restoreTag] (Undo).
  Future<PersonTagSnapshot> deleteTag(String id) async {
    final snapshot = await _repository.personTagDelete(
      id: id,
      clientOpId: _uuid.v4(),
    );
    await load();
    return snapshot;
  }

  /// Brings a deleted tag back under the same id.
  Future<void> restoreTag(PersonTagSnapshot snapshot) async {
    await _repository.personTagRestore(
      snapshot: snapshot,
      clientOpId: _uuid.v4(),
    );
    await load();
  }

  Future<void> setAutoTagShownInFilters({
    required int kind,
    required bool show,
  }) async {
    final updated = await _repository.personAutoTagPrefSet(
      kind: kind,
      showInFilters: show,
    );
    _autoTags = [
      for (final t in _autoTags)
        if (t.kind == kind) updated else t,
    ];
    _emit();
  }

  Future<void> addToTag({required String personId, required String tagId}) =>
      applyMembership([
        PersonTagMemberOp(tagId: tagId, personId: personId, add: true),
      ]);

  Future<void> removeFromTag({
    required String personId,
    required String tagId,
  }) => applyMembership([
    PersonTagMemberOp(tagId: tagId, personId: personId, add: false),
  ]);

  /// Keeps an inherited tag on [personId]: the marker goes away and the
  /// membership stays.
  Future<void> keepInherited({
    required String personId,
    required String tagId,
  }) => applyMembership([
    PersonTagMemberOp(tagId: tagId, personId: personId, add: false, keep: true),
  ]);

  /// Creates an own tag and puts it last in the list. With [fromAutoKind]
  /// the server fills it with the people of that automatic tag, so the
  /// membership index is reloaded; likewise with [fromBeaconId], which fills
  /// it with the other members of that Request.
  Future<PersonTag> createTag({
    required String name,
    String? glyph,
    int? color,
    int? fromAutoKind,
    String? fromBeaconId,
  }) async {
    final tag = await _repository.personTagCreate(
      name: name,
      glyph: glyph,
      color: color,
      fromAutoKind: fromAutoKind,
      fromBeaconId: fromBeaconId,
      clientOpId: _uuid.v4(),
    );
    if (fromAutoKind != null || fromBeaconId != null) {
      await load();
    } else {
      _tags = [..._tags, tag]..sort((a, b) => a.ord.compareTo(b.ord));
      _emit();
    }
    return tag;
  }

  /// Whether participant tagging is available for this Request viewer.
  bool canTagFromParticipants({
    required bool viewerIsMember,
    required bool isRequest,
  }) => allowsParticipantTagging(
    viewerIsMember: viewerIsMember,
    isRequest: isRequest,
  );

  /// Eligibility is pure: rendering the menu does not need the tag index.
  static bool allowsParticipantTagging({
    required bool viewerIsMember,
    required bool isRequest,
  }) => viewerIsMember && isRequest;

  /// Renames or recolours own tag [id].
  Future<PersonTag> updateTag({
    required String id,
    String? name,
    String? glyph,
    int? color,
  }) async {
    final tag = await _repository.personTagUpdate(
      id: id,
      name: name,
      glyph: glyph,
      color: color,
      clientOpId: _uuid.v4(),
    );
    _tags = [
      for (final t in _tags)
        if (t.id == id) tag else t,
    ];
    _emit();
    return tag;
  }

  /// Applies [ops] to the index and sends them as one batch; the ops that
  /// change nothing are dropped, and a failed send rolls the index back.
  Future<void> applyMembership(List<PersonTagMemberOp> ops) async {
    final changed = <PersonTagMemberOp>[];
    final undo = <void Function()>[];

    for (final op in ops) {
      if (op.keep) {
        final tag = _inherited[op.tagId];
        if (tag == null || !tag.containsKey(op.personId)) continue;
        final inviterId = tag.remove(op.personId);
        if (tag.isEmpty) _inherited.remove(op.tagId);
        changed.add(op);
        undo.add(() => _putInherited(op.tagId, op.personId, inviterId));
        _emit();
        continue;
      }
      if (!_setMember(op.tagId, op.personId, op.add)) continue;
      String? removedInviter;
      var hadInherited = false;
      if (!op.add) {
        final inheritedTag = _inherited[op.tagId];
        if (inheritedTag != null && inheritedTag.containsKey(op.personId)) {
          hadInherited = true;
          removedInviter = inheritedTag.remove(op.personId);
          if (inheritedTag.isEmpty) _inherited.remove(op.tagId);
        }
      }
      changed.add(op);
      final inviterBackup = removedInviter;
      final restoreInherited = hadInherited;
      undo.add(() {
        _setMember(op.tagId, op.personId, !op.add);
        if (restoreInherited) {
          _putInherited(op.tagId, op.personId, inviterBackup);
        }
      });
    }
    if (changed.isEmpty) return;
    // One id per batch, reused by every retry so the server applies it once.
    final clientOpId = _uuid.v4();
    for (var attempt = 1; ; attempt++) {
      try {
        await _repository.personTagMembersApply(
          ops: changed,
          clientOpId: clientOpId,
        );
        return;
      } catch (_) {
        if (attempt < _applyAttempts) continue;
        for (final rollback in undo.reversed) {
          rollback();
        }
        rethrow;
      }
    }
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _subscription.cancel();
    await _accountSubscription?.cancel();
    await _changes.close();
  }

  /// Sets the membership in the index; false when it already was so.
  bool _setMember(String tagId, String personId, bool add) {
    final people = _members.putIfAbsent(tagId, () => <String>{});
    final changed = add ? people.add(personId) : people.remove(personId);
    if (changed) _emit();
    return changed;
  }

  void _reloadInherited(List<PersonTagMembers> memberships) {
    _inherited.clear();
    for (final m in memberships) {
      if (m.inherited.isEmpty) continue;
      _inherited[m.tagId] = {
        for (final i in m.inherited) i.personId: i.inviterId,
      };
    }
  }

  void _putInherited(String tagId, String personId, String? inviterId) {
    _inherited.putIfAbsent(tagId, () => <String, String?>{})[personId] =
        inviterId;
  }

  /// Follow the signed-in account for the lifetime of this shared store.
  void bindAccountChanges(Stream<String> accountChanges) {
    _accountSubscription ??= accountChanges.listen(_onAccountChanged);
  }

  void _onAccountChanged(String accountId) {
    final previous = _accountId;
    _accountId = accountId;
    if (previous == null || previous == accountId) return;
    _accountGeneration++;
    _timer?.cancel();
    _lastRevision = null;
    _loaded = false;
    _initialLoad = null;
    _tags = const [];
    _autoTags = const [];
    _suggestionState = null;
    _members.clear();
    _inherited.clear();
    _emit();
    if (_requested && accountId.isNotEmpty) {
      unawaited(
        ensureLoaded().catchError((Object error, StackTrace stack) {
          logger.warning('people tags account load failed', error, stack);
        }),
      );
    }
  }

  void _onChange(RealtimeEntityChange change) {
    final revision = change.revision;
    final last = _lastRevision;
    if (revision != null) {
      if (last != null && revision <= last) return;
      _lastRevision = revision;
    }
    _timer?.cancel();
    _timer = Timer(_debounce, () => unawaited(_refetch()));
  }

  Future<void> _refetch() async {
    try {
      await load();
    } catch (e, s) {
      logger.warning('people tags refetch failed', e, s);
    }
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }
}
