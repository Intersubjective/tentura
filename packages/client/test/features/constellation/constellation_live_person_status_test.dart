import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/app/router/root_router.gr.dart' show HomeRoute;
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_presence_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_presence_halo_layer.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/field_status_wire.dart';
import 'fixtures/field_viewer_session.dart';

const _desktop = Size(1200, 900);

Future<void> _pumpStatus(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder _within(Finder parent, String copy) => find.descendant(
  of: parent,
  matching: find.text(copy),
);

final _noStatusCopy = RegExp(
  r'offline|last seen|не в сети|был[аи]? в сети',
  caseSensitive: false,
);

void _expectNoOfflineCopy(Finder parent) {
  expect(
    find.descendant(
      of: parent,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            _noStatusCopy.hasMatch(
              widget.data ?? widget.textSpan?.toPlainText() ?? '',
            ),
        description: 'offline or last-seen status text',
      ),
    ),
    findsNothing,
  );
}

void main() {
  testWidgets('the watch includes mapped bonds but not ineligible people', (
    tester,
  ) async {
    await withFieldStatus(tester, (cubit, _, _) async {
      final field = cubit.state.field!;
      final mapped = cubit.state.composition!.eligiblePersonIds;
      expect(field.peers.map((peer) => peer.id), contains(statusOffMapBond));
      expect(mapped, isNot(contains(statusOffMapBond)));
      expect(
        mapped,
        containsAll([
          statusViewer.id,
          statusTemporary,
          statusVisibleNonContact,
          statusBond,
        ]),
      );
      expect(field.directContactIds, isNot(contains(statusVisibleNonContact)));
      expect(
        field.mapPlaceholders.map((person) => person.id),
        contains(statusPhantom),
      );

      final watch = fieldStatusWatchIds(cubit.state);
      for (final excluded in [
        statusOffMapBond,
        statusTemporary,
        statusVisibleNonContact,
        statusViewer.id,
        statusPhantom,
      ]) {
        expect(
          watch,
          isNot(contains(excluded)),
          reason: '$excluded must not be watched',
        );
      }
      expect(watch, containsAll([statusContact, statusBond]));
    }, mixed: true);
  });

  testWidgets(
    'the Field route replaces a single watch only as mapped people change',
    (
      tester,
    ) async {
      final wire = FieldPresenceWire();
      addTearDown(wire.close);
      final removed = statusContacts.keys.last;
      var omit = <String>{};
      final session = FieldViewerSession(
        tester,
        presence: PresenceRepository(wire.service),
        fieldResponse: () =>
            fieldStatusResponse(many: true, omitContacts: omit, viewerId: 'a'),
      );
      await session.run(() async {
        Future<void> refresh() async {
          final fetched = session.count('a', 'ConstellationFieldFetch');
          await session.refreshField();
          expect(session.count('a', 'ConstellationFieldFetch'), fetched + 1);
          expect(session.field.state.loadError, isNull);
        }

        expect(session.field.state.loadError, isNull);
        expect(
          session.field.state.composition!.eligiblePersonIds,
          contains(removed),
        );
        final allPeople = {...statusContacts.keys, statusBond};
        await refresh();
        final afterSameField = List.of(wire.sent);
        omit = {removed};
        await refresh();
        expect(
          session.field.state.composition!.eligiblePersonIds,
          isNot(contains(removed)),
        );
        final afterShrink = List.of(wire.sent);
        omit = {};
        await refresh();
        expect(
          session.field.state.composition!.eligiblePersonIds,
          contains(removed),
        );
        await refresh();
        final afterGrowth = List.of(wire.sent);
        expect(
          session.requests.map((request) => request.operation),
          everyElement(
            isIn([
              'ConstellationFieldFetch',
              'ConstellationTagMagnets',
              'FieldHiddenItems',
            ]),
          ),
          reason:
              'Opening/refreshing the map never fetches individual statuses',
        );
        expect(
          {
            'same': afterSameField,
            'shrink': afterShrink,
            'growth': afterGrowth,
          },
          {
            'same': [watchingFieldPeers(allPeople)],
            'shrink': [
              watchingFieldPeers(allPeople),
              watchingFieldPeers({...allPeople}..remove(removed)),
            ],
            'growth': [
              watchingFieldPeers(allPeople),
              watchingFieldPeers({...allPeople}..remove(removed)),
              watchingFieldPeers(allPeople),
            ],
          },
        );
      });
      expect(
        wire.sent.last,
        watchingFieldPeers({}),
        reason: 'Leaving the route releases its watch',
      );
    },
  );

  testWidgets(
    'covering the mounted Field drops its watch until it is visible again',
    (tester) async {
      final wire = FieldPresenceWire();
      addTearDown(wire.close);
      final session = FieldViewerSession(
        tester,
        presence: PresenceRepository(wire.service),
        fieldResponse: () => fieldStatusResponse(viewerId: 'a'),
      );
      const cover = 'TestRequestRoute';
      late RootStackRouter router;
      await session.run(
        () async {
          final field = session.field;
          expect(
            field.state.composition!.eligiblePersonIds,
            contains(statusBond),
          );
          final open = List.of(wire.sent);
          unawaited(router.push(const PageRouteInfo<void>(cover)));
          await session.pump();
          expect(find.text('Covered by a Request'), findsOneWidget);
          expect(
            find.byType(ConstellationScreen, skipOffstage: false),
            findsOneWidget,
          );
          expect(field.isClosed, isFalse);
          expect(wire.sent, [...open, watchingFieldPeers({})]);

          router.pop();
          await session.pump();
          expect(find.text('Covered by a Request'), findsNothing);
          expect(find.byType(ConstellationScreen), findsOneWidget);
          expect(wire.sent, [...open, watchingFieldPeers({}), ...open]);
          expect(open, [
            watchingFieldPeers({statusContact, statusBond}),
          ]);
        },
        routeHome: (home) => router = RootStackRouter.build(
          routes: [
            AutoRoute(
              page: PageInfo(HomeRoute.name, builder: (_) => home),
              path: '/',
              initial: true,
            ),
            AutoRoute(
              page: PageInfo(
                cover,
                builder: (_) =>
                    const Scaffold(body: Text('Covered by a Request')),
              ),
              path: '/request',
            ),
          ],
        ),
      );
    },
  );

  testWidgets('only eligible online people get halos on the map', (
    tester,
  ) async {
    await withFieldStatus(tester, (cubit, wire, _) async {
      final presence = ConstellationPresenceCubit(
        initialWatchIds: fieldStatusWatchIds(cubit.state),
        watchIds: const Stream.empty(),
        repository: PresenceRepository(wire.service),
      );
      try {
        await pumpConstellationBody(
          tester,
          cubit,
          size: _desktop,
          presence: presence,
          disableAnimations: true,
        );
        final graphIds = {
          for (final graphId in cubit.orderedNodeIdsForPaint())
            if (cubit.graphController.nodePayloadForId(graphId)
                case final node?)
              node.id: graphId,
        };
        final people = [
          statusContact,
          statusBond,
          statusViewer.id,
          statusTemporary,
          statusVisibleNonContact,
          statusPhantom,
        ];
        expect(graphIds.keys, containsAll(people));
        Set<String> haloPeople() {
          final painters = tester
              .widgetList<CustomPaint>(find.byType(CustomPaint))
              .map((paint) => paint.painter)
              .whereType<ConstellationPresenceHaloPainter>();
          return {
            for (final person in people)
              if (painters.any(
                (painter) => painter.geometryOf(graphIds[person]!) != null,
              ))
                person,
          };
        }

        expect(haloPeople(), isEmpty);
        wire.pushBatch({for (final id in people) id: 'online'});
        await _pumpStatus(tester);
        expect(presence.state, {statusContact, statusBond});
        final onlineHalos = haloPeople();
        wire.push(statusBond, 'offline');
        await _pumpStatus(tester);
        expect(haloPeople(), {statusContact});
        expect(onlineHalos, {
          statusContact,
          statusBond,
        }, reason: 'An indirect bond person gains a halo only while online');
      } finally {
        await presence.close();
      }
    }, mixed: true);
  });

  for (final (locale, online, size) in [
    (const Locale('en'), 'Online', _desktop),
    (const Locale('ru'), 'В сети', kPhoneSurface),
  ]) {
    testWidgets(
      'the open Field person panel updates online status in place (${locale.languageCode})',
      (tester) async {
        await withFieldStatus(tester, (cubit, wire, _) async {
          if (size == kPhoneSurface) await usePhoneSurface(tester);
          final panel = find.byType(GraphPersonContextPanel);
          await pumpConstellationBody(
            tester,
            cubit,
            size: size,
            locale: locale,
            disableAnimations: true,
          );
          cubit.selectPerson(statusBond);
          await tester.pumpAndSettle();
          expect(_within(panel, statusBondName), findsWidgets);
          expect(_within(panel, online), findsNothing);
          _expectNoOfflineCopy(panel);
          cubit.selectPerson(null);
          await tester.pumpWidget(const SizedBox.shrink());

          final presence = ConstellationPresenceCubit(
            initialWatchIds: const {statusBond},
            watchIds: const Stream.empty(),
            repository: PresenceRepository(wire.service),
          );
          try {
            await pumpConstellationBody(
              tester,
              cubit,
              size: size,
              locale: locale,
              presence: presence,
              disableAnimations: true,
            );
            cubit.selectPerson(statusBond);
            await tester.pumpAndSettle();
            final name = _within(panel, statusBondName).first;
            expect(name, findsOneWidget);

            wire.push(statusBond, 'online');
            await _pumpStatus(tester);
            expect(presence.isOnline(statusBond), isTrue);
            final status = _within(panel, online);
            final statusCount = status.evaluate().length;
            final belowName =
                statusCount == 1 &&
                tester.getTopLeft(status).dy > tester.getTopLeft(name).dy;
            expect(name, findsOneWidget);
            expect(tester.takeException(), isNull);

            wire.push(statusBond, 'offline');
            await _pumpStatus(tester);
            expect(name, findsOneWidget);
            expect(status, findsNothing);
            _expectNoOfflineCopy(panel);
            expect(tester.takeException(), isNull);
            expect(
              statusCount,
              1,
              reason: 'The open panel must display $online',
            );
            expect(
              belowName,
              isTrue,
              reason: 'Status belongs under the person’s name',
            );
          } finally {
            await presence.close();
          }
        });
      },
    );
  }
}
