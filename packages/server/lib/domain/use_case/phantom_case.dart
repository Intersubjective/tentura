import 'dart:convert';
import 'dart:math' show min;

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/consts.dart' show kTitleMaxLength, kTitleMinLength;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';

import 'package:tentura_server/domain/capability/capability_slug_validation.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/effective_limits_service.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_repository_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';
import 'package:tentura_server/utils/id.dart';

import 'contact_case.dart';
import 'contact_check_case.dart';
import 'forward_case.dart';

const kPhantomRemovalRequestLimit = 5;

typedef PhantomImportContact = ({
  String name,
  List<String> emails,
  List<String> phones,
});
typedef PhantomImportResult = ({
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
  String name,
  List<String> emails,
  List<String> phones,
});

typedef _ImportChunkResult = ({
  List<PhantomImportedContact> created,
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
  final ContactCheckCase _contactChecks;
  final EffectiveLimitsService _limits;
  final LockStepHook? _lockStepHook;

  Future<String> create({
    required String ownerId,
    required String name,
    String? emoji,
    ConstellationAnchorPosition? position,
  }) {
    final displayName = ContactCase.normalizeName(name);
    _validateEmoji(emoji);
    return _ownerGraph.run(
      {ownerId},
      ownerId,
      (scope) => _createInScope(
        scope,
        ownerId: ownerId,
        name: displayName,
        emoji: emoji,
        position: position,
      ),
    );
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
  }) => _withSharedSource(viewerId, id, (scope, name) async {
    final copyId = await _copyToMap(scope, viewerId, id, name);
    return saveInvite(ownerId: viewerId, id: copyId, rotate: false);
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
  ) async {
    final owner = await _repository.findForeignOwner(viewerId, id);
    if (owner == null) throw const IdNotFoundException();
    return _ownerGraph.run({viewerId, owner}, viewerId, (scope) async {
      final name = await _repository.readSharedName(
        scope,
        viewerId: viewerId,
        sourceOwnerId: owner,
        id: id,
      );
      if (name == null) throw const IdNotFoundException();
      return action(scope, name);
    });
  }

  /// Reusing a client operation ID with the same rows resumes after the last
  /// committed chunk. A call without an ID starts a new import.
  Future<PhantomImportResult> createBatch({
    required String ownerId,
    required List<PhantomImportContact> contacts,
    required bool keepContacts,
    required String? clientOpId,
  }) async {
    const chunkSize = 20;
    final rows = <_ImportRow>[];
    final refused = <({int rowIndex, PhantomImportRefusal reason})>[];
    final payload = clientOpId == null ? null : <Object?>[keepContacts];
    for (final (index, contact) in contacts.indexed) {
      final trimmedName = contact.name.trim();
      final emails = contact.emails.map(normalizeAuthEmail).toList();
      payload?.add([trimmedName, emails, contact.phones]);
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
        name: name,
        emails: _limitedDetails(emails),
        phones: keepContacts
            ? _limitedDetails(
                contact.phones.where((phone) => phone.trim().isNotEmpty),
              )
            : const [],
      ));
    }

    final created = <({int rowIndex, String id, bool? alreadyOnTentura})>[];
    PhantomImportKey? key;
    if (clientOpId != null) {
      // Raw input limits can refuse rows whose normalized values still match.
      final encoded = jsonEncode([
        payload,
        for (final row in refused) [row.rowIndex, row.reason.name],
      ]);
      key = (
        id: clientOpId,
        digest: sha256.convert(utf8.encode(encoded)).toString(),
      );
    }
    DateTime? startedAt;
    for (
      var offset = 0;
      offset < rows.length || (offset == 0 && key != null);
      offset += chunkSize
    ) {
      final chunk = rows.sublist(offset, min(offset + chunkSize, rows.length));
      final result = await _importChunk(
        ownerId,
        chunk,
        key: key,
        startedAt: startedAt,
        chunkIndex: offset ~/ chunkSize,
        keepContacts: keepContacts,
      );
      startedAt = result?.startedAt;
      if (result?.reachedDailyLimit ?? false) {
        _contactChecks.logDailyLimit(ownerId);
      }
      final imported = result?.created ?? const [];
      created.addAll([
        for (final (index, row) in imported.indexed)
          (
            rowIndex: chunk[index].index,
            id: row.id,
            alreadyOnTentura: row.alreadyOnTentura,
          ),
      ]);
      if (imported.length < chunk.length) {
        final reason = result == null
            ? PhantomImportRefusal.retryable
            : PhantomImportRefusal.capReached;
        refused.addAll([
          for (final row in rows.skip(offset + imported.length))
            (rowIndex: row.index, reason: reason),
        ]);
        break;
      }
    }
    refused.sort((a, b) => a.rowIndex.compareTo(b.rowIndex));
    return (created: created, refused: refused);
  }

  List<String> _limitedDetails(Iterable<String> values) {
    final unique = <String>{};
    for (final value in values) {
      if (value.isNotEmpty) unique.add(value);
      if (unique.length == kContactImportMaxDetailsPerKind) break;
    }
    return unique.toList();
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
          final created = [
            for (final (index, row) in prior.indexed)
              (
                id: row.id,
                checkedEmailCount: row.checkedEmailCount,
                checkedEmailMask: row.checkedEmailMask,
                alreadyOnTentura: row.alreadyOnTentura == true
                    ? await _contactChecks.hasVisibleEmailMatch(
                        ownerId,
                        switch ((row.checkedEmailMask, row.checkedEmailCount)) {
                          (final mask?, _) => [
                            for (final (i, email) in rows[index].emails.indexed)
                              if (mask & (1 << i) != 0) email,
                          ],
                          (_, final count?) =>
                            rows[index].emails.take(count).toList(),
                          _ => rows[index].emails,
                        },
                      )
                    : row.alreadyOnTentura,
              ),
          ];
          readyToCommit = true;
          return (
            created: created,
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
      var reachedDailyLimit = false;
      for (final row in rows.take(remaining)) {
        final id = generateId('PH');
        await _repository.insert(
          scope,
          ownerId: ownerId,
          id: id,
          name: row.name,
          emoji: null,
        );
        // A cache hit can follow an unanswered email. Persist the exact
        // checked set as well as the prefix recognized by older servers.
        var checkedEmailCount = 0;
        var checkedEmailMask = 0;
        var anyEmailMatched = false;
        for (var i = 0; i < row.emails.length || i < row.phones.length; i++) {
          final email = i < row.emails.length ? row.emails[i] : null;
          await _repository.saveImportedContactPoints(
            scope,
            ownerId: ownerId,
            id: id,
            email: email == null
                ? null
                : (normalized: email, keep: keepContacts),
            keptPhone: i < row.phones.length ? row.phones[i] : null,
          );
          if (email == null) continue;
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
        created.add((
          id: id,
          checkedEmailCount: checkedEmailCount,
          checkedEmailMask: checkedEmailMask,
          alreadyOnTentura: anyEmailMatched
              ? true
              : (checkedEmailMask != 0 &&
                        checkedEmailMask == (1 << row.emails.length) - 1
                    ? false
                    : null),
        ));
      }
      if (created.isNotEmpty) {
        await _peopleTags.addImportedPhantoms(
          scope,
          ownerId: ownerId,
          phantomIds: [for (final row in created) row.id],
        );
      }
      if (key != null) {
        await _repository.recordImportedChunk(
          scope,
          ownerId,
          key,
          chunkIndex,
          operationStart,
          created,
        );
      }
      readyToCommit = true;
      return (
        created: created,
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

  Future<List<String>> capabilityLabels({
    required String ownerId,
    required String id,
  }) async =>
      await _repository.capabilityLabels(ownerId, id) ??
      (throw const IdNotFoundException());

  Future<bool> setCapabilityLabels({
    required String ownerId,
    required String id,
    required List<String> slugs,
  }) {
    final validated = validateCapabilitySlugPayload(slugs);
    return _ownerGraph.run({ownerId}, ownerId, (scope) async {
      final found = await _repository.replaceCapabilityLabels(
        scope,
        ownerId: ownerId,
        id: id,
        slugs: validated,
      );
      if (!found) throw const IdNotFoundException();
      return true;
    });
  }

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
  }) {
    if (note.runes.length > kForwardNoteMaxLength) {
      throw const PayloadTooLargeException(
        description:
            'A forward note must be at most $kForwardNoteMaxLength characters long',
      );
    }
    final id = generateId('PF');
    return _withInviteLocks(
      ownerId,
      phantomId,
      (scope) async {
        final parentEdgeId = await _forwardCase.checkPhantomForward(
          beaconId: beaconId,
          senderId: ownerId,
        );
        final code = await _saveInvite(
          scope,
          ownerId: ownerId,
          id: phantomId,
          rotate: false,
        );
        await _pendingForwards.record(
          scope,
          id: id,
          phantomId: phantomId,
          senderId: ownerId,
          beaconId: beaconId,
          parentForwardEdgeId: parentEdgeId,
          note: note,
        );
        return code;
      },
      forwardBeaconId: beaconId,
    );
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
