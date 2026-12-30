import 'dart:convert';
import 'dart:math' show min;

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/consts.dart' show kTitleMaxLength, kTitleMinLength;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/entity/phantom_invite.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/effective_limits_service.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/port/person_note_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';
import 'package:tentura_server/utils/id.dart';

import 'agent_people_import.dart';
import 'contact_case.dart';
import 'contact_check_case.dart';
import 'forward_case.dart';
import 'person_note_case.dart';

const kPhantomRemovalRequestLimit = 5;

typedef PhantomImportContact = ({
  String name,
  List<String> emails,
  List<String> phones,
});

final class PhantomImportRow {
  const PhantomImportRow(
    this.contact, {
    this.emoji,
    this.note,
    this.tagIds = const [],
    this.capabilities = const [],
  });

  final PhantomImportContact contact;
  final String? emoji;
  final String? note;
  final List<String> tagIds;
  final List<String> capabilities;
}

typedef PhantomImportResult = ({
  List<({int rowIndex, String id})> existing,
  List<({int rowIndex, String id, bool? alreadyOnTentura})> created,
  List<({int rowIndex, PhantomImportRefusal reason})> refused,
});

enum PhantomImportRefusal {
  shortName,
  emailTooLong,
  phoneTooLong,
  capReached,
  retryable,
}

typedef _ImportRow = ({
  int index,
  String? emoji,
  String? note,
  List<String> tagIds,
  String name,
  List<String> emails,
  List<String> phones,
});

typedef _ImportChunkResult = ({
  PhantomImportChunk chunk,
  DateTime startedAt,
  bool reachedDailyLimit,
});

@lazySingleton
final class PhantomCase {
  const PhantomCase(
    this._ownerGraph,
    this._repository,
    this._postLock,
    this._forwardCase,
    this._pendingForwards,
    this._peopleTags,
    this._notes,
    this._contactChecks,
    this._limits, {
    this._lockStepHook,
  });

  final OwnerGraphTransactionPort _ownerGraph;
  final PhantomRepositoryPort _repository;
  final PostLockPort _postLock;
  final ForwardCase _forwardCase;
  final PhantomPendingForwardRepositoryPort _pendingForwards;
  final ScopedPeopleTagsRepositoryPort _peopleTags;
  final PersonNoteRepositoryPort _notes;
  final ContactCheckCase _contactChecks;
  final EffectiveLimitsService _limits;
  final LockStepHook? _lockStepHook;

  Future<String> create({
    required String ownerId,
    required String name,
    String? emoji,
    ConstellationAnchorPosition? position,
    String? note,
    List<String> tagIds = const [],
    List<String> capabilities = const [],
  }) {
    final displayName = ContactCase.normalizeName(name);
    _validateEmoji(emoji);
    if (note != null) PersonNoteCase.validateBody(note);
    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      if (tagIds.isNotEmpty) {
        await _peopleTags.requireOwnedTags(ownerId, tagIds);
      }
      final id = await _createInScope(
        scope,
        ownerId: ownerId,
        name: displayName,
        emoji: emoji,
        position: position,
      );
      await _saveNote(scope, ownerId, id, note);
      if (tagIds.isNotEmpty) {
        await _peopleTags.addImportedPhantoms(
          scope,
          ownerId: ownerId,
          tagsByPhantom: {id: tagIds},
          importedTag: false,
        );
      }
      return id;
    });
  }

  Future<void> _saveNote(
    OwnerGraphScope scope,
    String ownerId,
    String id,
    String? note,
  ) async {
    if (note != null) {
      await _notes.upsert(scope, ownerId, PersonSubject.phantom(id), note);
    }
  }

  Future<String> _createInScope(
    OwnerGraphScope scope, {
    required String ownerId,
    required String name,
    String? emoji,
    ConstellationAnchorPosition? position,
  }) async {
    await _repository.requireActiveCapacity(scope, ownerId);
    final id = generateId('PH');
    await _repository.insert(
      scope,
      ownerId: ownerId,
      id: id,
      name: name,
      emoji: emoji,
      position: position,
    );
    return id;
  }

  Future<String> addToMyMap({required String viewerId, required String id}) =>
      _withSharedSource(
        viewerId,
        id,
        (scope, name) => _copyToMap(scope, viewerId, id, name),
      );

  Future<String> inviteFromShared({
    required String viewerId,
    required String id,
  }) async => (await prepareSharedInvite(viewerId: viewerId, id: id)).code;

  Future<({String id, String code})> prepareSharedInvite({
    required String viewerId,
    required String id,
  }) => _withSharedSource(viewerId, id, (scope, name) async {
    final copyId = await _copyToMap(scope, viewerId, id, name);
    return (
      id: copyId,
      code: await saveInvite(ownerId: viewerId, id: copyId, rotate: false),
    );
  });

  Future<bool> requestRemoval({required String viewerId, required String id}) =>
      _withSharedSource(viewerId, id, (scope, _) async {
        await _repository.recordRemovalRequest(
          scope,
          viewerId,
          id,
          limit: kPhantomRemovalRequestLimit,
        );
        return true;
      });

  Future<bool> hideSharedEntry({
    required String viewerId,
    required String id,
  }) => _withSharedSource(viewerId, id, (scope, _) async {
    await _repository.hideSharedEntry(scope, viewerId, id);
    return true;
  });

  Future<bool> unhideSharedEntry({
    required String viewerId,
    required String id,
  }) => _ownerGraph.run({viewerId}, viewerId, (scope) async {
    final removed = await _repository.unhideSharedEntry(scope, viewerId, id);
    if (!removed) throw const IdNotFoundException();
    return true;
  });

  Future<List<({String id, String displayName, String ownerDisplayName})>>
  hiddenSharedEntries({required String viewerId}) =>
      _repository.hiddenSharedEntries(viewerId);

  Future<String> _copyToMap(
    OwnerGraphScope scope,
    String viewerId,
    String sourceId,
    String name,
  ) async {
    final existing = await _repository.findActiveCopy(
      scope,
      viewerId,
      sourceId,
    );
    if (existing != null) return existing;
    final id = await _createInScope(scope, ownerId: viewerId, name: name);
    await _repository.rememberCopy(scope, viewerId, sourceId, id);
    return id;
  }

  Future<T> _withSharedSource<T>(
    String viewerId,
    String id,
    Future<T> Function(OwnerGraphScope, String) action,
  ) => withSharedOwners(viewerId, id, (scope, owner) async {
    final name = await _repository.readSharedName(
      scope,
      viewerId: viewerId,
      sourceOwnerId: owner,
      id: id,
    );
    if (name == null) throw const IdNotFoundException();
    return action(scope, name);
  });

  /// Enclose a shared action and its operation receipt in one transaction.
  /// The action still checks visibility under both locks in _withSharedSource.
  Future<T> withSharedOwners<T>(
    String viewerId,
    String id,
    Future<T> Function(OwnerGraphScope, String) action,
  ) async {
    final owner = await _repository.findForeignOwner(viewerId, id);
    if (owner == null) throw const IdNotFoundException();
    return _ownerGraph.run(
      {viewerId, owner},
      viewerId,
      (scope) => action(scope, owner),
    );
  }

  /// Reusing a client operation ID with the same rows resumes after the last
  /// committed chunk. A call without an ID starts a new import.
  Future<PhantomImportResult> createBatch({
    required String ownerId,
    required List<PhantomImportContact> contacts,
    required bool keepContacts,
    required String? clientOpId,
  }) => importRows(
    ownerId: ownerId,
    contacts: contacts.map(PhantomImportRow.new).toList(),
    keepContacts: keepContacts,
    clientOpId: clientOpId,
  );

  Future<
    ({
      List<_ImportRow> rows,
      List<({int rowIndex, PhantomImportRefusal reason})> refused,
      PhantomImportKey? key,
    })
  >
  _prepareImport({
    required String ownerId,
    required List<PhantomImportRow> contacts,
    required bool keepContacts,
    String? operationId,
  }) async {
    final rows = <_ImportRow>[];
    final refused = <({int rowIndex, PhantomImportRefusal reason})>[];
    final payload = operationId == null ? null : <Object?>[keepContacts];
    final tagIds = {for (final row in contacts) ...row.tagIds};
    if (tagIds.isNotEmpty) await _peopleTags.requireOwnedTags(ownerId, tagIds);
    for (final (index, row) in contacts.indexed) {
      final contact = row.contact;
      _validateEmoji(row.emoji);
      if (row.note case final note?) PersonNoteCase.validateBody(note);
      final trimmedName = contact.name.trim();
      final emails = contact.emails.map(normalizeAuthEmail).toList();
      // Keep the original payload digest for retries, including ignored labels.
      payload?.add([
        trimmedName,
        emails,
        contact.phones,
        if (row.emoji != null ||
            row.note != null ||
            row.tagIds.isNotEmpty ||
            row.capabilities.isNotEmpty)
          [row.emoji, row.note, row.tagIds, row.capabilities],
      ]);
      final name = String.fromCharCodes(
        trimmedName.runes.take(kTitleMaxLength),
      );
      if (name.runes.length < kTitleMinLength) {
        if (contacts.length == 1) {
          throw const IdWrongException.contactNameLength();
        }
        refused.add((rowIndex: index, reason: PhantomImportRefusal.shortName));
        continue;
      }
      if (contact.emails.any(
        (email) => email.runes.length > kContactImportMaxEmailLength,
      )) {
        refused.add((
          rowIndex: index,
          reason: PhantomImportRefusal.emailTooLong,
        ));
        continue;
      }
      if (contact.phones.any(
        (phone) => phone.runes.length > kContactImportMaxPhoneLength,
      )) {
        refused.add((
          rowIndex: index,
          reason: PhantomImportRefusal.phoneTooLong,
        ));
        continue;
      }
      rows.add((
        index: index,
        emoji: row.emoji,
        note: row.note,
        tagIds: row.tagIds,
        name: name,
        emails: _limitedDetails(emails),
        phones: keepContacts
            ? _limitedDetails(
                contact.phones.where((phone) => phone.trim().isNotEmpty),
              )
            : const [],
      ));
    }

    PhantomImportKey? key;
    if (operationId != null) {
      // Raw input limits can refuse rows whose normalized values still match.
      final encoded = jsonEncode([
        payload,
        for (final row in refused) [row.rowIndex, row.reason.name],
      ]);
      key = (
        id: operationId,
        digest: sha256.convert(utf8.encode(encoded)).toString(),
      );
    }
    return (rows: rows, refused: refused, key: key);
  }

  Future<PhantomImportResult> importRows({
    required String ownerId,
    required List<PhantomImportRow> contacts,
    required bool keepContacts,
    String? clientOpId,
  }) async {
    const chunkSize = 20;
    final (:rows, :refused, :key) = await _prepareImport(
      ownerId: ownerId,
      contacts: contacts,
      keepContacts: keepContacts,
      operationId: clientOpId,
    );
    final existing = <({int rowIndex, String id})>[];
    final created = <({int rowIndex, String id, bool? alreadyOnTentura})>[];
    DateTime? startedAt;
    for (
      var offset = 0;
      offset < rows.length || (offset == 0 && key != null);
      offset += chunkSize
    ) {
      final chunkIndex = offset ~/ chunkSize;
      final chunk = rows.sublist(offset, min(offset + chunkSize, rows.length));
      final result = await _importChunk(
        ownerId,
        chunk,
        key: key,
        startedAt: startedAt,
        chunkIndex: chunkIndex,
        keepContacts: keepContacts,
      );
      startedAt = result?.startedAt;
      if (result?.reachedDailyLimit ?? false) {
        _contactChecks.logDailyLimit(ownerId);
      }
      if (result == null) {
        refused.addAll([
          for (final row in rows.skip(offset))
            (rowIndex: row.index, reason: PhantomImportRefusal.retryable),
        ]);
        break;
      }
      final saved = result.chunk.created.iterator;
      for (final (index, row) in chunk.indexed) {
        if (result.chunk.existing[index] case final id?) {
          existing.add((rowIndex: row.index, id: id));
        } else if (saved.moveNext()) {
          created.add((
            rowIndex: row.index,
            id: saved.current.id,
            alreadyOnTentura: saved.current.alreadyOnTentura,
          ));
        } else {
          refused.add((
            rowIndex: row.index,
            reason: PhantomImportRefusal.capReached,
          ));
        }
      }
    }
    refused.sort((a, b) => a.rowIndex.compareTo(b.rowIndex));
    return (created: created, existing: existing, refused: refused);
  }

  Future<ImportLimits> _importLimits(
    OwnerGraphScope scope,
    String ownerId,
  ) async {
    final limits = await _limits.forOwner(ownerId);
    return (
      cap: limits.activePhantomCap,
      remaining: await _repository.remainingActiveCapacity(
        scope,
        ownerId,
        cap: limits.activePhantomCap,
      ),
      daily: limits.contactCheckDaily,
    );
  }

  /// Preview and write resolve against one locked owner snapshot. The receipt,
  /// bindings, private details and effects commit together, including when all
  /// rows conflict and there are no entity effects to record.
  Future<AgentPeopleImport> resolvePeople({
    required String ownerId,
    required List<PhantomImportRow> contacts,
    required Map<int, String> clientKeys,
    required AgentOperationPort operations,
    required AgentOperationKey key,
    AgentOperationAcquired? claim,
  }) async {
    final prepared = await _prepareImport(
      ownerId: ownerId,
      contacts: contacts,
      keepContacts: true,
    );
    if (prepared.refused.isNotEmpty) {
      throw const IdWrongException(description: 'Invalid contact row');
    }
    // Older versions committed chunks of this same operation independently.
    // Resume only its uncommitted suffix, even for name-only contacts.
    final previous = claim != null && claim.completedChunks.isNotEmpty
        ? await operations.effects(key)
        : const <AgentOperationEffect>[];
    final rows = prepared.rows.skip(previous.length).toList();
    final selection = [
      for (final row in rows)
        (
          keyDigest: switch (clientKeys[row.index]) {
            final value? =>
              sha256
                  .convert(utf8.encode(jsonEncode([ownerId, value])))
                  .toString(),
            null => null,
          },
          emails: row.emails,
        ),
    ];
    var reachedDailyLimit = false;
    final result = await _ownerGraph.run({ownerId}, ownerId, (scope) async {
      final limits = await _importLimits(scope, ownerId);
      final saved = await _repository.findImportMatches(
        scope,
        ownerId,
        {for (final row in selection) ?row.keyDigest},
        {for (final row in selection) ...row.emails},
      );
      final plan = AgentPeopleImport.resolve(
        selection,
        saved,
        limits.remaining,
      );
      if (claim == null) return AgentPeopleImport(plan, limits);
      final bound = {for (final person in saved) ?person.keyDigest};
      final tags = <String, List<String>>{};
      for (final (i, outcome) in plan.indexed) {
        final row = rows[i];
        if (outcome case NewPerson(:final id)) {
          // Like the app import, a new person's emails spend contact checks.
          final inserted = await _insertImportedPerson(
            scope,
            ownerId,
            row,
            id,
            keepContacts: true,
            checkEmails: true,
          );
          reachedDailyLimit |= inserted.reachedDailyLimit;
          if (inserted.contact.alreadyOnTentura ?? false) {
            plan[i] = NewPerson.saved(id, onTentura: true);
          }
          tags[id] = row.tagIds;
          // Each saved person can take a while; keep the claim alive so the
          // completion below still holds it.
          await operations.renewLease(key, claim.fence);
        }
        if (outcome case NewPerson(:final id) || ExistingPerson(:final id)) {
          final digest = selection[i].keyDigest;
          if (digest != null && bound.add(digest)) {
            await _repository.bindImportKey(scope, ownerId, id, digest);
          }
        }
      }
      if (tags.isNotEmpty) {
        // Only the tags the caller asked for: no implicit Imported tag.
        await _peopleTags.addImportedPhantoms(
          scope,
          ownerId: ownerId,
          tagsByPhantom: tags,
          importedTag: false,
        );
      }
      final result = AgentPeopleImport(
        [
          for (final effect in previous)
            if (effect.outcome == AgentEffectOutcome.created)
              NewPerson.saved(effect.entityId)
            else
              ExistingPerson(effect.entityId),
          ...plan,
        ],
        (
          cap: limits.cap,
          remaining: limits.remaining - tags.length,
          daily: limits.daily,
        ),
      );
      await operations.complete(
        key,
        claim.fence,
        result.receipt,
        effects: result.effects.skip(previous.length).toList(),
        chunkIndex: claim.completedChunks.length,
      );
      return result;
    });
    if (reachedDailyLimit) _contactChecks.logDailyLimit(ownerId);
    return result;
  }

  Future<AgentPeopleImport> replayPeople(
    String ownerId,
    AgentOperationResult receipt,
    List<AgentOperationEffect> effects,
  ) async {
    final limits = switch (receipt.fields) {
      {
        'active_phantom_cap_count': final int cap,
        'active_phantom_remaining_count': final int remaining,
        'contact_check_daily_count': final int daily,
      } =>
        (cap: cap, remaining: remaining, daily: daily),
      _ => await _ownerGraph.run(
        {ownerId},
        ownerId,
        (scope) => _importLimits(scope, ownerId),
      ),
    };
    return AgentPeopleImport.replay(receipt, effects, limits);
  }

  List<String> _limitedDetails(Iterable<String> values) {
    final unique = <String>{};
    for (final value in values) {
      if (value.isNotEmpty) unique.add(value);
      if (unique.length == kContactImportMaxDetailsPerKind) break;
    }
    return unique.toList();
  }

  Future<({PhantomImportedContact contact, bool reachedDailyLimit})>
  _insertImportedPerson(
    OwnerGraphScope scope,
    String ownerId,
    _ImportRow row,
    String id, {
    required bool keepContacts,
    required bool checkEmails,
  }) async {
    await _repository.insert(
      scope,
      ownerId: ownerId,
      id: id,
      name: row.name,
      emoji: row.emoji,
    );
    await _saveNote(scope, ownerId, id, row.note);
    // A cache hit can follow an unanswered email. Persist the exact
    // checked set as well as the prefix recognized by older servers.
    var reachedDailyLimit = false;
    var checkedEmailCount = 0;
    var checkedEmailMask = 0;
    var anyEmailMatched = false;
    for (var i = 0; i < row.emails.length || i < row.phones.length; i++) {
      final email = i < row.emails.length ? row.emails[i] : null;
      await _repository.saveImportedContactPoints(
        scope,
        ownerId: ownerId,
        id: id,
        email: email == null ? null : (normalized: email, keep: keepContacts),
        keptPhone: i < row.phones.length ? row.phones[i] : null,
      );
      if (email == null || !checkEmails) continue;
      final check = await _contactChecks.checkImportedEmail(
        ownerId,
        email,
      );
      if (check == null) continue;
      if (checkedEmailCount == i) checkedEmailCount++;
      checkedEmailMask |= 1 << i;
      anyEmailMatched |= check.alreadyOnTentura;
      reachedDailyLimit |= check.reachedDailyLimit;
    }
    return (
      contact: (
        id: id,
        checkedEmailCount: checkedEmailCount,
        checkedEmailMask: checkedEmailMask,
        alreadyOnTentura: anyEmailMatched
            ? true
            : (checkedEmailMask != 0 &&
                      checkedEmailMask == (1 << row.emails.length) - 1
                  ? false
                  : null),
      ),
      reachedDailyLimit: reachedDailyLimit,
    );
  }

  Future<_ImportChunkResult?> _importChunk(
    String ownerId,
    List<_ImportRow> rows, {
    required PhantomImportKey? key,
    required DateTime? startedAt,
    required int chunkIndex,
    required bool keepContacts,
  }) async {
    var readyToCommit = false;
    Future<_ImportChunkResult> write(OwnerGraphScope scope) async {
      readyToCommit = false;
      await _lockStepHook?.pause(LockStepHook.importAfterScope);
      var operationStart = startedAt ?? DateTime.timestamp();
      if (key != null) {
        if (startedAt == null) {
          await _repository.deleteExpiredImportChunks(scope, ownerId);
        }
        final progress = await _repository.findImportedChunk(
          scope,
          ownerId,
          key,
          chunkIndex,
        );
        // Every chunk shares the first commit's replay window. If it expired
        // between transactions, refuse to append to a replacement operation.
        if (startedAt != null &&
            (progress == null ||
                !startedAt.isAtSameMomentAs(progress.startedAt))) {
          throw phantomImportReplayRejected;
        }
        operationStart = progress?.startedAt ?? operationStart;
        if (progress?.chunk case final prior?) {
          // Revalidate positive matches against current visibility. A replay
          // must never turn a saved miss or an unchecked row into a match.
          // Legacy chunks have no check counts and revalidate the whole row.
          final newRows = [
            for (final (i, row) in rows.indexed)
              if (!prior.existing.containsKey(i)) row,
          ];
          final created = [
            for (final (index, row) in prior.created.indexed)
              (
                id: row.id,
                checkedEmailCount: row.checkedEmailCount,
                checkedEmailMask: row.checkedEmailMask,
                alreadyOnTentura: row.alreadyOnTentura == true
                    ? await _contactChecks.hasVisibleEmailMatch(
                        ownerId,
                        switch ((row.checkedEmailMask, row.checkedEmailCount)) {
                          (final mask?, _) => [
                            for (final (i, email)
                                in newRows[index].emails.indexed)
                              if (mask & (1 << i) != 0) email,
                          ],
                          (_, final count?) =>
                            newRows[index].emails.take(count).toList(),
                          _ => newRows[index].emails,
                        },
                      )
                    : row.alreadyOnTentura,
              ),
          ];
          readyToCommit = true;
          return (
            chunk: (created: created, existing: prior.existing),
            startedAt: operationStart,
            reachedDailyLimit: false,
          );
        }
      }

      final limits = await _limits.forOwner(ownerId);
      final remaining = await _repository.remainingActiveCapacity(
        scope,
        ownerId,
        cap: limits.activePhantomCap,
      );
      final created = <PhantomImportedContact>[];
      final existing = <int, String>{};
      final tagsByPhantom = <String, List<String>>{};
      var reachedDailyLimit = false;
      for (final (index, row) in rows.indexed) {
        if (row.emails.isNotEmpty) {
          final match = await _repository.findImportedPerson(
            scope,
            ownerId,
            row.emails,
          );
          if (match != null) {
            existing[index] = match;
            continue;
          }
        }
        if (created.length >= remaining) continue;
        final id = generateId('PH');
        final saved = await _insertImportedPerson(
          scope,
          ownerId,
          row,
          id,
          keepContacts: keepContacts,
          checkEmails: true,
        );
        tagsByPhantom[id] = row.tagIds;
        created.add(saved.contact);
        reachedDailyLimit |= saved.reachedDailyLimit;
      }
      if (created.isNotEmpty) {
        await _peopleTags.addImportedPhantoms(
          scope,
          ownerId: ownerId,
          tagsByPhantom: tagsByPhantom,
        );
      }
      final chunk = (created: created, existing: existing);
      if (key != null) {
        await _repository.recordImportedChunk(
          scope,
          ownerId,
          key,
          chunkIndex,
          operationStart,
          chunk,
        );
      }
      readyToCommit = true;
      return (
        chunk: chunk,
        startedAt: operationStart,
        reachedDailyLimit: reachedDailyLimit,
      );
    }

    try {
      return await _ownerGraph.run({ownerId}, ownerId, write);
    } on Exception catch (error) {
      // An uncertain commit needs a replay with the original operation ID.
      if (startedAt == null || readyToCommit || error is ExceptionBase) {
        rethrow;
      }
      Logger('PhantomCase').warning(
        'Contact import stopped after a committed chunk (${error.runtimeType})',
      );
      return null;
    }
  }

  /// Append contact points without looking up accounts or spending checks.
  Future<void> phantomContactsSet({
    required String ownerId,
    required String id,
    required List<String> emails,
    required bool keepContacts,
  }) {
    final normalized = emails.map(normalizeAuthEmail).toSet();
    if (normalized.length > kContactImportMaxDetailsPerKind ||
        normalized.any(
          (email) =>
              email.length > kContactImportMaxEmailLength ||
              !isValidAuthEmailFormat(email),
        )) {
      throw const IdWrongException(
        description: 'Invalid email contact details',
      );
    }
    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      if (await _repository.lockOwnedProfile(scope, ownerId, id) == null) {
        throw IdNotFoundException(id: id);
      }
      for (final email in normalized) {
        final existing = await _repository.findImportedPerson(
          scope,
          ownerId,
          [email],
          phantomId: id,
        );
        if (existing != null) continue;
        await _repository.saveImportedContactPoints(
          scope,
          ownerId: ownerId,
          id: id,
          email: (normalized: email, keep: keepContacts),
          keptPhone: null,
        );
      }
    });
  }

  Future<List<String>> capabilityLabels({
    required String ownerId,
    required String id,
  }) async {
    if (!await _repository.ownsPhantom(ownerId, id)) {
      throw const IdNotFoundException();
    }
    return const [];
  }

  Future<bool> setCapabilityLabels({
    required String ownerId,
    required String id,
    required List<String>? slugs,
  }) async {
    await capabilityLabels(ownerId: ownerId, id: id);
    return true;
  }

  /// Unlike a full profile replacement, omitted fields keep their locked values.
  Future<bool> patchProfile({
    required String ownerId,
    required String id,
    String? name,
    String? emoji,
  }) => _ownerGraph.run({ownerId}, ownerId, (scope) async {
    final current = await _repository.lockOwnedProfile(scope, ownerId, id);
    if (current == null) throw IdNotFoundException(id: id);
    return update(
      ownerId: ownerId,
      id: id,
      name: name ?? current.name,
      emoji: emoji ?? current.emoji,
    );
  });

  Future<bool> update({
    required String ownerId,
    required String id,
    required String name,
    String? emoji,
  }) {
    final displayName = ContactCase.normalizeName(name);
    _validateEmoji(emoji);
    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      final found = await _repository.update(
        scope,
        ownerId: ownerId,
        id: id,
        name: displayName,
        emoji: emoji,
      );
      if (!found) throw IdNotFoundException(id: id);
      return true;
    });
  }

  static void _validateInviteBatch(List<String> ids) {
    if (ids.isEmpty ||
        ids.length > kPhantomInviteBatchLimit ||
        ids.toSet().length != ids.length) {
      throw const IdWrongException(
        description: 'Expected 1 to $kPhantomInviteBatchLimit distinct people',
      );
    }
  }

  /// Each publication phase takes the owner scope before any Post locks.
  Future<T> withPostRecipientScope<T>(
    String ownerId,
    Future<T> Function(OwnerGraphScope) action,
  ) => _ownerGraph.run({ownerId}, ownerId, action);

  /// Prepares personal invite codes and pending deliveries for an open Post.
  /// Does not send invitations or admit recipients to the Post. [checkOnly]
  /// runs the same refusals before status commit without issuing any codes.
  Future<Map<String, String>> preparePostRecipients({
    required String ownerId,
    required String beaconId,
    required List<String> ids,
    Map<String, String> notes = const {},
    bool checkOnly = false,
  }) {
    _validateInviteBatch(ids);
    final noteById = {for (final id in ids) id: notes[id] ?? ''};
    final recipientIds = noteById.keys.toList(growable: false);
    noteById.values.forEach(_validateForwardNote);
    return withPostRecipientScope(ownerId, (scope) async {
      await _forwardCase.checkPostPhantomPreparation(
        beaconId: beaconId,
        authorId: ownerId,
      );
      final invites = await _repository.ensureInvites(
        scope,
        ownerId: ownerId,
        ids: recipientIds,
        requestId: null,
        mode: checkOnly
            ? PhantomInviteBatchMode.checkAll
            : PhantomInviteBatchMode.ensureAll,
      );
      final codes = <String, String>{};
      for (final invite in invites) {
        final id = invite.phantomId;
        final code =
            invite.code ?? (throw StateError('Expected a live invite for $id'));
        await _pendingForwards.record(
          scope,
          id: generateId('PF'),
          phantomId: id,
          senderId: ownerId,
          beaconId: beaconId,
          parentForwardEdgeId: null,
          note: noteById[id] ?? '',
        );
        codes[id] = code;
      }
      return codes;
    });
  }

  Future<List<PhantomInvite>> phantomInviteEnsureBatch({
    required String ownerId,
    required List<String> ids,
    String? requestId,
    bool createMissing = true,
  }) {
    _validateInviteBatch(ids);
    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      // A new draft for a Request queues its share, so the link opens it and
      // the person receives it on signup. Same lock order as [shareRequest].
      var share = createMissing ? requestId : null;
      if (share != null) await _postLock.lockForPostMutation(share);
      // The caller's own unpublished draft is never queued or attached: the
      // person gets the plain link and nothing is delivered after publishing.
      if (share != null &&
          await _forwardCase.isOwnDraftRequest(
            beaconId: share,
            senderId: ownerId,
          )) {
        share = null;
      }
      final invites = await _repository.ensureInvites(
        scope,
        ownerId: ownerId,
        ids: ids,
        requestId: requestId,
        mode: createMissing
            ? PhantomInviteBatchMode.ensure
            : PhantomInviteBatchMode.lookup,
      );
      final unshared = [
        for (final invite in invites)
          if (invite.code != null && invite.share == null) invite.phantomId,
      ];
      if (share == null || unshared.isEmpty) return invites;
      final parentEdgeId = await _forwardCase.checkPhantomForward(
        beaconId: share,
        senderId: ownerId,
      );
      for (final id in unshared) {
        await _pendingForwards.record(
          scope,
          id: generateId('PF'),
          phantomId: id,
          senderId: ownerId,
          beaconId: share,
          parentForwardEdgeId: parentEdgeId,
          note: '',
        );
      }
      final created = {
        for (final invite in invites)
          if (invite.created) invite.phantomId,
      };
      return [
        for (final invite in await _repository.ensureInvites(
          scope,
          ownerId: ownerId,
          ids: ids,
          requestId: share,
          mode: PhantomInviteBatchMode.lookup,
        ))
          if (invite.code case final code?)
            PhantomInvite.ready(
              invite.phantomId,
              code,
              created: created.contains(invite.phantomId),
              share: invite.share,
              shareQueued: unshared.contains(invite.phantomId),
            )
          else
            invite,
      ];
    });
  }

  Future<String> saveInvite({
    required String ownerId,
    required String id,
    required bool rotate,
  }) => _withInviteLocks(
    ownerId,
    id,
    (scope) => _saveInvite(scope, ownerId: ownerId, id: id, rotate: rotate),
  );

  Future<String> _saveInvite(
    OwnerGraphScope scope, {
    required String ownerId,
    required String id,
    required bool rotate,
  }) async {
    final inviteId = await _repository.saveInvite(
      scope,
      ownerId: ownerId,
      id: id,
      rotate: rotate,
    );
    if (inviteId == null) throw IdNotFoundException(id: id);
    return inviteId;
  }

  Future<
    List<
      ({
        String id,
        String phantomId,
        String senderId,
        String beaconId,
        String displayName,
        PhantomPendingForwardState state,
        String? mergeId,
        bool isAccount,
      })
    >
  >
  pendingForRequest({
    required String viewerId,
    required String beaconId,
  }) async {
    final rows = await _pendingForwards.listForRequest(
      viewerId: viewerId,
      beaconId: beaconId,
    );
    bool needsForwardableRequest(PhantomPendingForwardState state) =>
        state == PhantomPendingForwardState.pending ||
        state == PhantomPendingForwardState.offered;

    final forwardableSenders = <String>{};
    for (final senderId in {
      for (final row in rows)
        if (needsForwardableRequest(row.state)) row.senderId,
    }) {
      if (await _forwardCase.canForwardRequestNow(
        beaconId: beaconId,
        senderId: senderId,
      )) {
        forwardableSenders.add(senderId);
      }
    }
    return [
      for (final row in rows)
        (
          id: row.id,
          phantomId: row.phantomId,
          senderId: row.senderId,
          beaconId: beaconId,
          displayName: row.displayName,
          isAccount: row.isAccount,
          state:
              !forwardableSenders.contains(row.senderId) &&
                  needsForwardableRequest(row.state)
              ? PhantomPendingForwardState.lapsed
              : row.state,
          mergeId: forwardableSenders.contains(row.senderId)
              ? row.mergeId
              : null,
        ),
    ];
  }

  /// Records a pending Request forward and returns the person's invite code.
  Future<String> forwardRequest({
    required String ownerId,
    required String phantomId,
    required String beaconId,
    required String note,
    bool preapprove = false,
  }) async => (await shareRequest(
    ownerId: ownerId,
    phantomId: phantomId,
    beaconId: beaconId,
    note: note,
    preapprove: preapprove,
  )).code;

  Future<({String code, bool changed, String pendingId})> shareRequest({
    required String ownerId,
    required String phantomId,
    required String beaconId,
    required String note,
    bool preapprove = false,
    AgentOperationKey? agentOperation,
  }) {
    _validateForwardNote(note);
    final id = generateId('PF');
    final approval = preapprove ? agentOperation : null;
    return _withInviteLocks(
      ownerId,
      phantomId,
      (scope) async {
        final parentEdgeId = await _forwardCase.checkPhantomForward(
          preapprove: preapprove,
          agentOperation: approval,
          beaconId: beaconId,
          senderId: ownerId,
        );
        final code = await _saveInvite(
          scope,
          ownerId: ownerId,
          id: phantomId,
          rotate: false,
        );
        final changed = await _pendingForwards.record(
          scope,
          preapprove: preapprove,
          agentOperation: approval,
          id: id,
          phantomId: phantomId,
          senderId: ownerId,
          beaconId: beaconId,
          parentForwardEdgeId: parentEdgeId,
          note: note,
        );
        return (code: code, changed: changed, pendingId: id);
      },
      forwardBeaconId: beaconId,
    );
  }

  static void _validateForwardNote(String note) {
    if (note.runes.length > kForwardNoteMaxLength) {
      throw const PayloadTooLargeException(
        description:
            'A forward note must be at most $kForwardNoteMaxLength characters long',
      );
    }
  }

  Future<bool> delete({required String ownerId, required String id}) =>
      _withInviteLocks(ownerId, id, (scope) async {
        if (!await _repository.delete(scope, ownerId: ownerId, id: id)) {
          throw IdNotFoundException(id: id);
        }
        return true;
      });

  Future<T> _withInviteLocks<T>(
    String ownerId,
    String id,
    Future<T> Function(OwnerGraphScope scope) action, {
    String? forwardBeaconId,
  }) async {
    // A worker can still be linking this entry while its last committed
    // state is queued. Reject the action before waiting on that worker.
    final joining = await _repository.findJoiningName(
      ownerId: ownerId,
      id: id,
    );
    if (joining != null) throw PhantomJoiningException(joining);

    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      if (forwardBeaconId != null) {
        await _postLock.lockForPostMutation(forwardBeaconId);
      }
      final name = await _repository.lockInvitesAndFindJoiningName(
        scope,
        ownerId: ownerId,
        id: id,
      );
      if (name != null) throw PhantomJoiningException(name);
      return action(scope);
    });
  }

  Future<bool> dismissLinkHint({
    required String ownerId,
    required String phantomId,
    required String userId,
  }) => _ownerGraph.run({ownerId}, ownerId, (scope) async {
    final found = await _repository.dismissLinkHint(
      scope,
      ownerId: ownerId,
      phantomId: phantomId,
      userId: userId,
    );
    if (!found) throw IdNotFoundException(id: phantomId);
    return true;
  });

  static void _validateEmoji(String? emoji) {
    if (emoji != null && emoji.runes.length > 8) {
      throw const IdWrongException(
        description: 'Emoji must be at most 8 characters long',
      );
    }
  }
}
