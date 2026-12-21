import 'dart:async';

import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../entity/person_note.dart';
import '../exception.dart';
import '../port/phantom_repository_port.dart';

enum PhantomCreationField { tags, note, photo }

typedef PhantomCreationResult = ({
  String id,
  Map<PhantomCreationField, AsyncError> failures,
});

/// One add-person sheet owns this case and serializes its actions. Keep the
/// acknowledged id and completed writes so retrying reuses the same entry.
final class PhantomCreationCase {
  PhantomCreationCase(
    this._phantoms,
    this._peopleTags,
    this._uploadPhoto,
    this._saveNote, {
    this._onInviteChanged,
    this._reachability,
  });

  final PhantomRepositoryPort _phantoms;
  final PeopleTagsCase _peopleTags;
  final Future<void> Function(PhantomNoteSubject, ImagePicked) _uploadPhoto;
  final Future<void> Function(PhantomNoteSubject, String) _saveNote;

  final Future<void> Function()? _onInviteChanged;
  final NetworkReachabilityPort? _reachability;

  Future<String>? _createRequest;
  Map<PhantomCreationField, Future<void> Function()>? _pendingDetails;

  bool get hasStarted => _createRequest != null;

  List<PersonTag> get tags => _peopleTags.tags;
  Future<void> loadTags() => _peopleTags.ensureLoaded();

  Future<PersonTag> createTag(String name, String? glyph, int color) =>
      _peopleTags.createTag(name: name, glyph: glyph, color: color);

  Future<PhantomCreationResult> save({
    required String name,
    required ConstellationAnchorPosition? position,
    required Set<String> tagIds,
    required String? note,
    String? emoji,
    ImagePicked? photo,
  }) async {
    // Refuse a new create while offline, before locking the draft or sending
    // anything. A transport failure after dispatch is not safe to retry.
    if (_createRequest == null && _reachability?.isOnline == false) {
      throw const ConnectionUplinkException();
    }
    // A lost response can follow a committed create. Only a confirmed
    // refusal lets this sheet send another request.
    final request = _createRequest ??= _phantoms.create(
      name: name,
      emoji: emoji,
      position: position,
    );
    final String id;
    try {
      id = await request;
    } on PhantomWriteRefusedException {
      if (identical(_createRequest, request)) _createRequest = null;
      rethrow;
    }
    final subject = PhantomNoteSubject(id);
    final pending = _pendingDetails ??= {
      if (tagIds.isNotEmpty)
        PhantomCreationField.tags: () => _peopleTags.applyMembership([
          for (final tagId in tagIds)
            PersonTagMemberOp(tagId: tagId, personId: id, add: true),
        ]),
      if (note != null)
        PhantomCreationField.note: () => _saveNote(subject, note),
      if (photo != null)
        PhantomCreationField.photo: () => _uploadPhoto(subject, photo),
    };
    final failures = <PhantomCreationField, AsyncError>{};
    for (final entry in pending.entries) {
      try {
        await entry.value();
      } on Exception catch (error, trace) {
        failures[entry.key] = AsyncError(error, trace);
      }
    }
    pending.removeWhere((field, _) => !failures.containsKey(field));
    return (
      id: id,
      failures: Map<PhantomCreationField, AsyncError>.unmodifiable(failures),
    );
  }

  Future<String> ensureInvite(String id) async {
    final code = await _phantoms.inviteEnsure(id: id);
    await _onInviteChanged?.call();
    return code;
  }
}
