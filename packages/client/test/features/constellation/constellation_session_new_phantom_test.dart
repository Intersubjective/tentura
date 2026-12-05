// #1369: locally created «Not on Tentura yet» people stay «new» until selected.

@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/model/constellation_field_mapper.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_field_fetch.data.gql.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_new_ring_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _phantomId = 'PH0123456789ab';
const _phantomName = 'Анна с очень длинным именем для проверки переноса';
final _now = DateTime.utc(2026, 11, 24, 12);

class _PhantomFieldRepository implements ConstellationRepositoryPort {
  _PhantomFieldRepository(this._field);

  final ConstellationField _field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => _field;
}

ConstellationField _fieldWithPhantom() {
  final wire = constellationFieldWire(
    now: _now,
    viewerId: _viewer.id,
    phantoms: [
      constellationPhantomWire(_phantomId, _phantomName, now: _now),
    ],
  );
  return mapConstellationFieldFromFieldFetch(
    GConstellationFieldFetchData.fromJson(wire)!.constellationField,
  );
}

void main() {
  test(
    'constellationNewOnFieldGraphIds maps session phantom to fh: graph id',
    () {
      final graphId = FieldPhantomNode.graphIdFor(_phantomId);
      final ids = constellationNewOnFieldGraphIds(
        newPersonIds: const {},
        newPhantomIds: {_phantomId},
        viewerId: _viewer.id,
        isOnMap: (id) => id == graphId,
      );
      expect(ids, {graphId});
    },
  );

  test('Field fetch leaves placeholder without server isNew', () {
    final field = _fieldWithPhantom();
    expect(field.phantoms.single.id, _phantomId);
    expect(field.peers.any((p) => p.id == _phantomId), isFalse);
  });

  test('markSessionNewOnField survives reload until selectPhantom', () async {
    final fixture = ConstellationStoreFixture(
      _PhantomFieldRepository(_fieldWithPhantom()),
      accountId: _viewer.id,
    );
    final cubit = fixture.createCubit(viewer: _viewer);
    await cubit.load();
    expect(cubit.isNewOnField(_phantomId), isFalse);

    await cubit.markSessionNewOnField(_phantomId);
    expect(cubit.isNewOnField(_phantomId), isTrue);
    expect(cubit.state.sessionNewOnFieldIds, {_phantomId});

    await cubit.load();
    expect(cubit.isNewOnField(_phantomId), isTrue);

    cubit.selectPhantom(_phantomId);
    expect(cubit.isNewOnField(_phantomId), isFalse);
    expect(cubit.state.sessionNewOnFieldIds, isEmpty);
    expect(cubit.state.selectedPhantomId, _phantomId);
  });

  testWidgets(
    '375×667 RU: phantom list row shows Новый chip without overflow',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final fixture = ConstellationStoreFixture(
        _PhantomFieldRepository(_fieldWithPhantom()),
        accountId: _viewer.id,
      );
      final cubit = fixture.createCubit(viewer: _viewer);
      await cubit.load();
      await cubit.markSessionNewOnField(_phantomId);
      cubit.emit(cubit.state.copyWith(viewMode: ConstellationViewMode.text));

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('ru'),
          home: BlocProvider<ConstellationCubit>.value(
            value: cubit,
            child: const Scaffold(body: ConstellationTextView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(Key('constellation.text.new_chip.$_phantomId')),
        findsOneWidget,
      );
      expect(find.text('Новый'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'markSessionNewOnField is cleared by selectPerson when id overlaps',
    () async {
      final field = _fieldWithPhantom();
      final fixture = ConstellationStoreFixture(
        _PhantomFieldRepository(field),
        accountId: _viewer.id,
      );
      final cubit = fixture.createCubit(viewer: _viewer);
      await cubit.load();
      await cubit.markSessionNewOnField(_phantomId);
      cubit.selectPerson(_phantomId);
      expect(cubit.state.sessionNewOnFieldIds, isEmpty);
    },
  );
}
