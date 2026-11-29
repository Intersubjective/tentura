import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../entity/person_note.dart';
import '../exception.dart';
import '../port/phantom_repository_port.dart';

/// One add-person sheet owns this case and serializes its actions. Keep the
/// acknowledged id and completed writes so retrying reuses the same entry.
final class PhantomCreationCase {
  PhantomCreationCase(
    this._phantoms,
    this._peopleTags,
    this._uploadPhoto,
    this._saveNote, {
    this._onInviteChanged,
  });

  final PhantomRepositoryPort _phantoms;
  final PeopleTagsCase _peopleTags;
  final Future<void> Function(PhantomNoteSubject, ImagePicked) _uploadPhoto;
  final Future<void> Function(PhantomNoteSubject, String) _saveNote;

  final void Function()? _onInviteChanged;

  Future<String>? _createRequest;
  String? _createdId;
  bool _savedTags = false;
  bool _savedNote = false;
  bool _uploadedPhoto = false;

  bool get hasStarted => _createRequest != null;
  bool get hasCreatedPerson => _createdId != null;
  bool get hasSavedNote => _savedNote;
  bool get hasUploadedPhoto => _uploadedPhoto;

  List<PersonTag> get tags => _peopleTags.tags;
  Future<void> loadTags() => _peopleTags.ensureLoaded();

  Future<String> save({
    required String name,
    required ConstellationAnchorPosition position,
    required Set<String> tagIds,
    required String? note,
    String? emoji,
    ImagePicked? photo,
  }) async {
    // A lost response can follow a committed create. Only a confirmed
    // refusal lets this sheet send another request.
    final request = _createRequest ??= _phantoms.create(
      name: name,
      emoji: emoji,
      position: position,
    );
    final String id;
    try {
      id = _createdId ??= await request;
    } on PhantomWriteRefusedException {
      if (identical(_createRequest, request)) _createRequest = null;
      rethrow;
    }
    final subject = PhantomNoteSubject(id);
    if (!_savedTags && tagIds.isNotEmpty) {
      await _peopleTags.applyMembership([
        for (final tagId in tagIds)
          PersonTagMemberOp(tagId: tagId, personId: id, add: true),
      ]);
      _savedTags = true;
    }
    if (!_savedNote) {
      if (note != null) await _saveNote(subject, note);
      _savedNote = true;
    }
    if (photo != null && !_uploadedPhoto) {
      await _uploadPhoto(subject, photo);
      _uploadedPhoto = true;
    }
    return id;
  }

  Future<String> ensureInvite(String id) async {
    final code = await _phantoms.inviteEnsure(id: id);
    _onInviteChanged?.call();
    return code;
  }
}
