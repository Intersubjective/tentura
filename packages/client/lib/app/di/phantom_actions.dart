import 'dart:typed_data';

import 'package:get_it/get_it.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/private_avatar_repository.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/domain/use_case/phantom_creation_case.dart';
import 'package:tentura/features/phantoms/ui/bloc/person_notes_cubit.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

PhantomCreationCase newPhantomCreation() => PhantomCreationCase(
  GetIt.I<PhantomRepositoryPort>(),
  GetIt.I<PeopleTagsCase>(),
  uploadPrivatePersonAvatar,
  (subject, body) => GetIt.I<PersonNoteRepositoryPort>().save(subject, body),
  reachability: GetIt.I.maybeGet<NetworkReachabilityPort>(),
  onInviteChanged: () async {
    _invalidateInvites();
    await PhantomFieldAccess.enabled?.refresh();
  },
);

void _invalidateInvites() =>
    GetIt.I.maybeGet<InvitationRepository>()?.invalidate();

Future<ImagePicked?> pickPhantomImage() =>
    GetIt.I<ImageRepository>().pickImage();

const _privateAvatars = PrivateAvatarRepository();

Future<Uint8List> readPrivatePersonAvatar(String key) =>
    _privateAvatars.read(key);

Future<void> uploadPrivatePersonAvatar(
  PersonNoteSubject subject,
  ImagePicked photo,
) => _privateAvatars.upload(subject, photo);

Future<void> removePrivatePersonAvatar(PersonNoteSubject subject) =>
    _privateAvatars.remove(subject);

bool personNotesAvailable() => GetIt.I.isRegistered<PersonNoteRepositoryPort>();

PersonNotesCubit newPersonNotes(PersonNoteSubject subject) =>
    PersonNotesCubit(GetIt.I<PersonNoteRepositoryPort>(), subject);

/// Application actions for the owner-facing placeholder surfaces.
final class PhantomActions {
  PhantomActions() : _people = GetIt.I<PhantomRepositoryPort>();

  final PhantomRepositoryPort _people;

  Future<String> addToMyMap(String id) => _people.addToMyMap(id: id);

  Future<String> inviteFromShared(String id) async {
    final code = await _people.inviteFromShared(id: id);
    _invalidateInvites();
    return code;
  }

  Future<void> requestRemoval(String id) => _people.requestRemoval(id: id);

  Future<void> hideSharedEntry(String id) async {
    final field = GetIt.I.maybeGet<ConstellationFieldStoreCase>();
    final generation = field?.current.generation;
    await _people.hideSharedEntry(id: id);
    if (field != null && field.current.generation == generation) {
      field.applySharedPhantomHide(id);
    }
  }

  Future<void> unhideSharedEntry(String id) =>
      _people.unhideSharedEntry(id: id);

  Future<String> invite(String id, {required bool rotate}) async {
    final code = rotate
        ? await _people.inviteRotate(id: id)
        : await _people.inviteEnsure(id: id);
    _invalidateInvites();
    return code;
  }

  Future<Uri> forwardRequest({
    required String phantomId,
    required String beaconId,
    String? note,
    bool preapprove = false,
  }) async {
    final link = await _people.forwardRequest(
      phantomId: phantomId,
      beaconId: beaconId,
      note: note,
      preapprove: preapprove,
    );
    GetIt.I.maybeGet<ForwardRepository>()?.notifyForwardChanged(beaconId);
    return link;
  }

  Future<void> delete({required String id}) => _people.delete(id: id);

  Future<void> rename({
    required String id,
    required String name,
    required String? emoji,
  }) => _people.update(id: id, name: name, emoji: emoji);

  Future<void> link({required String phantomId, required String userId}) =>
      _people.link(phantomId: phantomId, userId: userId);

  Future<void> unmerge({required String phantomId, String? mergeId}) =>
      _people.unmerge(phantomId: phantomId, mergeId: mergeId);

  Future<void> hintDismiss({
    required String phantomId,
    required String userId,
  }) => _people.hintDismiss(phantomId: phantomId, userId: userId);

  Future<void> deleteTie(String id) => _people.deleteTie(id);

  Future<String> createTie({
    required String fromId,
    required String toId,
    required PhantomTieKind kind,
  }) => _people.createTie(fromId: fromId, toId: toId, kind: kind);

  static Future<List<String>> fetchCapabilityLabels(String phantomId) =>
      GetIt.I<CapabilityRepositoryPort>().fetchPhantomCapabilityLabels(
        phantomId,
      );

  static Future<void> setCapabilityLabels({
    required String phantomId,
    required List<String> slugs,
  }) => GetIt.I<CapabilityRepositoryPort>().setPhantomCapabilityLabels(
    phantomId: phantomId,
    slugs: slugs,
  );

  static bool get hasForwardableRequestSource =>
      GetIt.I.isRegistered<MyWorkRepository>();

  static Future<List<({String id, String name})>> forwardableRequests(
    String viewerId,
    DateTime now,
  ) async {
    final requests = await GetIt.I<MyWorkRepository>().fetchInit(
      userId: viewerId,
    );
    return {
      for (final beacon in [
        ...requests.authoredNonArchived,
        ...requests.helpOfferedNonArchived.map((row) => row.beacon),
        ...requests.obligationBeacons
            .where((row) => !row.viewerArchived)
            .map((row) => row.beacon),
      ])
        if (beacon.isRequest && beacon.viewerCanForwardAt(now))
          beacon.id: (id: beacon.id, name: beacon.title),
    }.values.toList();
  }
}

/// Shares the map's Field snapshot with the other placeholder surfaces.
final class PhantomFieldAccess {
  const PhantomFieldAccess._(this._field);

  static PhantomFieldAccess? get enabled {
    final field = GetIt.I.maybeGet<ConstellationFieldStoreCase>();
    return field != null && field.phantomsEnabled
        ? PhantomFieldAccess._(field)
        : null;
  }

  final ConstellationFieldStoreCase _field;

  ConstellationField? get field => _field.current.field;
  Stream<void> get changes => _field.changes;
  DateTime nowUtc() => _field.nowUtc();
  StoreLease lease() => _field.lease();
  Future<void> load() =>
      _field.requestRefresh(ConstellationRefreshReason.resume);
  Future<void> refresh() =>
      _field.requestRefresh(ConstellationRefreshReason.localWrite);
}
