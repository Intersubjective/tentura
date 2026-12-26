import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_hidden_item.dart';
import 'package:tentura/features/constellation/domain/port/constellation_field_hide_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../constellation/fixtures/constellation_case_builders.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';
import '../../support/phone_surface.dart';

final class _RecordingHidePort implements ConstellationFieldHidePort {
  final hideCalls = <({int targetKind, String targetId})>[];
  final unhideCalls = <({int targetKind, String targetId})>[];
  bool failHide = false;

  @override
  Future<void> hide({required int targetKind, required String targetId}) async {
    hideCalls.add((targetKind: targetKind, targetId: targetId));
    if (failHide) throw StateError('hide failed');
  }

  @override
  Future<void> unhide({
    required int targetKind,
    required String targetId,
  }) async {
    unhideCalls.add((targetKind: targetKind, targetId: targetId));
  }

  @override
  Future<List<ConstellationFieldHiddenItem>> fetchHiddenItems({
    String? cursor,
  }) async =>
      [];
}

ConstellationField _fieldWithBob() => ConstellationField(
  loadedAt: DateTime.utc(2026, 12, 1),
  context: '',
  peers: const [
    ConstellationPerson(id: 'ego', displayName: 'Ego'),
    ConstellationPerson(id: 'bob', displayName: 'Bob'),
  ],
  edges: const [
    ConstellationTrustEdgeEntity(src: 'ego', dst: 'bob', tier: 1),
  ],
  directContactIds: const ['bob'],
);

class _FakeAuthCubit extends Fake implements AuthCubit {
  _FakeAuthCubit(String id)
    : _state = AuthState(updatedAt: DateTime.utc(2026, 1, 1), currentAccountId: id);

  final AuthState _state;

  @override
  AuthState get state => _state;

  @override
  Stream<AuthState> get stream => Stream.value(_state);

  void setAccount(String id) {
    // Tests that swap accounts re-register GetIt instead.
  }
}

Future<void> _loadField(
  ConstellationFieldStoreCase store,
  ConstellationFieldHideCase hideCase,
) async {
  final cubit = ConstellationCubit(
    case_: store,
    viewer: const Profile(id: 'ego', displayName: 'Ego'),
    fieldHideCase: hideCase,
  );
  await cubit.stream.firstWhere((s) => s.field != null);
  await cubit.close();
}

void main() {
  late _RecordingHidePort port;
  late ConstellationFieldStoreCase store;
  late ConstellationFieldHideCase hideCase;

  setUp(() {
    port = _RecordingHidePort();
    store = constellationCaseForField(_fieldWithBob());
    hideCase = buildTestFieldHideCase(port, store);
    GetIt.I
      ..registerSingleton<Logger>(Logger('network-person-hide'))
      ..registerSingleton<AuthCubit>(_FakeAuthCubit('ego'))
      ..registerSingleton<ConstellationFieldHideCase>(hideCase);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  test('hiding from People removes the person from a loaded Field without reload',
      () async {
    final cubit = ConstellationCubit(
      case_: store,
      viewer: const Profile(id: 'ego', displayName: 'Ego'),
      fieldHideCase: hideCase,
    );
    addTearDown(cubit.close);
    await cubit.stream.firstWhere((s) => s.field != null);

    final result = await hideCase.hidePersonFromField(
      viewerId: 'ego',
      personId: 'bob',
    );
    expect(result.outcome, ConstellationPersonFieldHideOutcome.hidden);
    expect(port.hideCalls, hasLength(1));
    expect(cubit.state.hiddenPersonIds, contains('bob'));
    expect(store.current.hiddenPersonIds, contains('bob'));
  });

  test('Undo brings the person back on the Field', () async {
    final cubit = ConstellationCubit(
      case_: store,
      viewer: const Profile(id: 'ego', displayName: 'Ego'),
      fieldHideCase: hideCase,
    );
    addTearDown(cubit.close);
    await cubit.stream.firstWhere((s) => s.field != null);

    final result = await hideCase.hidePersonFromField(
      viewerId: 'ego',
      personId: 'bob',
    );
    final undone = await hideCase.undoHidePersonFromField(
      personId: 'bob',
      generationAtHide: result.generation,
    );
    expect(undone, isTrue);
    expect(port.unhideCalls, hasLength(1));
    expect(cubit.state.hiddenPersonIds, isNot(contains('bob')));
  });

  test('a server error leaves the Field unchanged', () async {
    port.failHide = true;
    final cubit = ConstellationCubit(
      case_: store,
      viewer: const Profile(id: 'ego', displayName: 'Ego'),
      fieldHideCase: hideCase,
    );
    addTearDown(cubit.close);
    await cubit.stream.firstWhere((s) => s.field != null);
    final peersBefore = cubit.state.field!.peers.map((p) => p.id).toList();

    final result = await hideCase.hidePersonFromField(
      viewerId: 'ego',
      personId: 'bob',
    );
    expect(result.outcome, ConstellationPersonFieldHideOutcome.failed);
    expect(store.current.hiddenPersonIds, isEmpty);
    await cubit.stream.firstWhere((s) => s.hiddenPersonIds.isEmpty);
    expect(cubit.state.hiddenPersonIds, isEmpty);
    expect(
      cubit.state.field!.peers.map((p) => p.id).toList(),
      peersBefore,
    );
  });

  test('a person who is not on the Field yields a dedicated outcome', () async {
    await _loadField(store, hideCase);
    final result = await hideCase.hidePersonFromField(
      viewerId: 'ego',
      personId: 'stranger',
    );
    expect(result.outcome, ConstellationPersonFieldHideOutcome.notOnField);
    expect(port.hideCalls, isEmpty);
  });

  test('after an account switch a stale undo does not touch the Field', () async {
    final result = await hideCase.hidePersonFromField(
      viewerId: 'ego',
      personId: 'bob',
    );
    expect(store.current.hiddenPersonIds, contains('bob'));

    final undone = await hideCase.undoHidePersonFromField(
      personId: 'bob',
      generationAtHide: result.generation - 1,
    );
    expect(undone, isFalse);
    expect(store.current.hiddenPersonIds, contains('bob'));
    expect(port.unhideCalls, isEmpty);
  });

  testWidgets('RU phone shows not-on-Field copy instead of a generic error', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final l10n = lookupL10n(const Locale('ru'));
    expect(
      l10n.constellationHidePersonNotOnField,
      'Этого человека нет на вашем «Поле».',
    );
  });
}