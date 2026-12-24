import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';

import '_use_case_base.dart';

// TODO(desloppify): remove once
// lib/data/repository/constellation_new_people_repository.dart imports
// kPersonTagSourceInherited from consts/people_tag_consts.dart; tracked in the
// deferred list of #1173 (constellation files are out of scope for the
// desloppify PRs).
/// Kept reachable from this library for callers that still import the
/// constants from here (the constellation new-people repository).
export 'package:tentura_server/consts/people_tag_consts.dart'
    show kPersonTagSourceInherited;

/// An owner's own tags: create, update, delete and restore. Names and glyphs
/// are private; they never go into exception text or log lines.
@Singleton(order: 2)
final class PeopleTagsCase extends UseCaseBase {
  PeopleTagsCase(
    this._tags, {
    required super.env,
    required super.logger,
  });

  final PeopleTagsRepositoryPort _tags;

  Future<List<PersonTag>> list({required String ownerId}) =>
      _tags.list(ownerId);

  Future<PersonTag> create({
    required String ownerId,
    required String name,
    required String clientOpId,
    String? glyph,
    int? color,
    int? fromAutoKind,
    String? fromBeaconId,
  }) async {
    if (fromAutoKind != null && fromBeaconId != null) throw _invalidTag();
    final trimmed = _validName(name);
    final tagGlyph = glyph == null
        ? _defaultGlyph(trimmed)
        : _validGlyph(glyph);
    return _tags.create(
      ownerId: ownerId,
      clientOpId: clientOpId,
      fingerprint: _fingerprint('create', [
        name,
        glyph,
        color,
        if (fromAutoKind != null || fromBeaconId != null) ...[
          fromAutoKind,
          fromBeaconId,
        ],
      ]),
      name: trimmed,
      glyph: tagGlyph,
      color: color == null ? null : _validColor(color),
      fromAutoKind: fromAutoKind == null ? null : _validKind(fromAutoKind),
      fromBeaconId: fromBeaconId,
    );
  }

  Future<PersonTag> update({
    required String ownerId,
    required String id,
    required String clientOpId,
    String? name,
    String? glyph,
    int? color,
    int? ord,
  }) async => _tags.update(
    ownerId: ownerId,
    clientOpId: clientOpId,
    fingerprint: _fingerprint('update', [id, name, glyph, color, ord]),
    id: id,
    name: name == null ? null : _validName(name),
    glyph: glyph == null ? null : _validGlyph(glyph),
    color: color == null ? null : _validColor(color),
    ord: ord,
  );

  Future<PersonTagSnapshot> delete({
    required String ownerId,
    required String id,
    required String clientOpId,
  }) async => _tags.delete(
    ownerId: ownerId,
    clientOpId: clientOpId,
    fingerprint: _fingerprint('delete', [id]),
    id: id,
  );

  Future<PersonTag> restore({
    required String ownerId,
    required PersonTagSnapshot snapshot,
    required String clientOpId,
  }) async {
    final tag = snapshot.tag;
    _validName(tag.name);
    _validGlyph(tag.glyph);
    _validColor(tag.color);
    if (tag.id.isEmpty ||
        snapshot.members.any(
          (member) => member.source < 0 || member.source > kPersonTagMaxSource,
        )) {
      throw _invalidTag();
    }
    return _tags.restore(
      ownerId: ownerId,
      clientOpId: clientOpId,
      fingerprint: _fingerprint('restore', [snapshot.toJson()]),
      snapshot: snapshot,
    );
  }

  /// Preflight an assistant batch using the app's tag field constraints.
  void validateFields({String? name, String? glyph, int? color}) {
    if (name != null) _validName(name);
    if (glyph != null) _validGlyph(glyph);
    if (color != null) _validColor(color);
  }

  Future<PersonTag> restoreByHandle({
    required ScopedPeopleTagsRepositoryPort repository,
    required String ownerId,
    required String handle,
    required String clientOpId,
  }) {
    if (!Uuid.isValidUUID(fromString: handle)) throw _invalidTag();
    return repository.restoreApply(
      ownerId: ownerId,
      handle: handle,
      clientOpId: clientOpId,
      fingerprint: _fingerprint('restore-apply', [handle]),
    );
  }

  /// [ops] are `{tagId, personId, op: add|remove|keep, source}`.
  /// `keep` converts an inherited membership to a manual one.
  Future<void> applyMembers({
    required String ownerId,
    required List<Map<String, dynamic>> ops,
    required String clientOpId,
  }) => applyMemberOps(
    ownerId: ownerId,
    ops: [for (final op in ops) _parseOp(ownerId, op)],
    clientOpId: clientOpId,
  );

  Future<void> applyMemberOps({
    required String ownerId,
    required List<PersonTagMemberOp> ops,
    required String clientOpId,
  }) {
    if (ops.length > kPersonTagMaxOpsPerCall) throw _invalidTag();
    return _tags.applyMembers(
      ownerId: ownerId,
      clientOpId: clientOpId,
      fingerprint: _fingerprint('members', [
        for (final o in ops) [o.tagId, o.personId, o.add, o.source, o.keep],
      ]),
      ops: ops,
    );
  }

  Future<List<PersonTagMembers>> memberships({required String ownerId}) =>
      _tags.memberships(ownerId);

  Future<List<String>> tagIdsOf({
    required String ownerId,
    required String personId,
  }) => _tags.tagIdsOf(ownerId, personId);

  Future<List<PersonAutoTagSummary>> autoTags({required String ownerId}) =>
      _tags.autoTags(ownerId);

  Future<PersonAutoTagSummary> setAutoTagPref({
    required String ownerId,
    required int kind,
    required bool showInFilters,
  }) async {
    final valid = PersonAutoTagKind.fromSmallint(_validKind(kind));
    return _tags.setAutoTagPref(
      ownerId: ownerId,
      kind: valid.smallintValue,
      showInFilters: showInFilters,
    );
  }

  Future<List<String>> autoTagMembers({
    required String ownerId,
    required int kind,
  }) => _tags.autoTagMembers(ownerId, _validKind(kind));

  Future<List<PersonAutoTagOf>> autoTagsOf({
    required String ownerId,
    required String personId,
  }) => _tags.autoTagsOf(ownerId, personId);

  Future<PersonTagSuggestionState> suggestionState({
    required String ownerId,
  }) => _tags.suggestionState(ownerId);

  /// [outcome] is `accepted`, `skipped`, `disabled` or `enabled`.
  Future<PersonTagSuggestionState> recordSuggestion({
    required String ownerId,
    required String outcome,
    required String clientOpId,
  }) {
    if (!_suggestionOutcomes.contains(outcome)) throw _invalidTag();
    return _tags.recordSuggestion(
      ownerId: ownerId,
      clientOpId: clientOpId,
      fingerprint: _fingerprint('suggestion', [outcome]),
      outcome: outcome,
    );
  }

  static const _suggestionOutcomes = {
    'accepted',
    'skipped',
    'disabled',
    'enabled',
  };

  static int _validKind(int kind) {
    if (!PersonAutoTagKind.values.any((k) => k.smallintValue == kind)) {
      throw _invalidTag();
    }
    return kind;
  }

  static PersonTagMemberOp _parseOp(String ownerId, Map<String, dynamic> op) {
    final tagId = op['tagId'] as String?;
    final personId = op['personId'] as String?;
    final kind = op['op'] as String?;
    final source = op['source'] as int?;
    if (tagId == null ||
        personId == null ||
        personId == ownerId ||
        (kind != 'add' && kind != 'remove' && kind != 'keep') ||
        source == null ||
        source < 0 ||
        source > kPersonTagMaxSource) {
      throw _invalidTag();
    }
    return PersonTagMemberOp(
      tagId: tagId,
      personId: personId,
      add: kind == 'add',
      source: source,
      keep: kind == 'keep',
    );
  }

  static PeopleTagsException _invalidTag() => PeopleTagsException(
    peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
  );

  static String _fingerprint(String op, List<Object?> payload) =>
      sha256.convert(utf8.encode(jsonEncode([op, ...payload]))).toString();

  static String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.runes.length > kPersonTagMaxNameLength) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
      );
    }
    return trimmed;
  }

  static String _validGlyph(String glyph) {
    if (glyph.isEmpty ||
        glyph.length > kPersonTagMaxGlyphUnits ||
        glyph.contains(_whitespace)) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
      );
    }
    return glyph;
  }

  static int _validColor(int color) {
    if (color < 0 || color >= kPersonTagColors) {
      throw PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
      );
    }
    return color;
  }

  static String _defaultGlyph(String trimmedName) =>
      String.fromCharCode(trimmedName.runes.first).toUpperCase();

  static final _whitespace = RegExp(r'\s');
}
