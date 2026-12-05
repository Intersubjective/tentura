@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_viewport_overlay.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/shared_phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Алекс');
const _anna = 'Upeer00000001';
const _boris = 'Upeer00000002';
const _dina = 'Upeer00000003';
const _owned = 'PH0123456789ab';
const _shared = 'PH0123456789cd';
const _request = 'Breq000000001';
const _title = 'Нужна лестница';
const _refreshedTitle = 'Нужна тележка';
const _prefix = 'constellation.mapNode:';
const _fetch = 'ConstellationFieldFetch';
final _now = DateTime.utc(2026, 11, 24);

Map<String, dynamic> _wireField(String title) {
  final refreshed = title == _refreshedTitle;
  final secondPerson = refreshed ? _dina : _boris;
  final response = constellationFieldWire(
    now: refreshed ? _now.add(const Duration(seconds: 1)) : _now,
    viewerId: _viewer.id,
    contacts: {_anna: 'Анна', secondPerson: refreshed ? 'Дина' : 'Борис'},
    phantoms: [constellationPhantomWire(_owned, 'Вера', now: _now)],
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['foreignPhantoms'] = [
    {
      '__typename': 'v2_ConstellationForeignPhantom',
      'id': _shared,
      'displayName': 'Глеб',
      'attribution': {
        '__typename': 'v2_ConstellationPhantomAttribution',
        'visibleOwners': [
          {
            '__typename': 'v2_ConstellationPhantomVisibleOwner',
            'id': _anna,
            'displayName': 'Анна',
          },
        ],
        'otherOwnerCount': 0,
      },
    },
  ];
  field['requests'] = [
    {
      '__typename': 'v2_ConstellationRequest',
      'id': _request,
      'authorId': _anna,
      'title': title,
      'status': 0,
      'needs': <String>[],
      'lastActivityAt': _now.toIso8601String(),
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': true,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'coverSource': 0,
      'has_unread': false,
    },
  ];
  final projection = field['anchorProjection'] as Map<String, dynamic>;
  projection['pinnedPeers'] = [
    for (final peer in field['peers'] as List<Map<String, dynamic>>)
      {...peer, 'visible': true, 'helpOfferCount': 0, 'coverSource': 0},
  ];
  projection['anchors'] = [
    for (final (id, x, y) in [
      (_viewer.id, 0.0, 0.0),
      (_anna, 1.0, -0.5),
      (secondPerson, refreshed ? -16.0 : 1.01, -0.5),
    ])
      {
        '__typename': 'v2_ConstellationAnchor',
        'targetKind': 'PERSON',
        'targetId': id,
        'xUnits': x,
        'yUnits': y,
        'coordinateSpaceVersion': 1,
        'revision': '1',
        'placedAt': _now.toIso8601String(),
      },
  ];
  return response;
}

final _viewport = find.byType(ConstellationViewportOverlay);

Map<String, String> _labels(WidgetTester tester, String title) {
  final l10n = L10n.of(tester.element(_viewport))!;
  return {
    'fp:${_viewer.id}': _viewer.displayName,
    'fp:$_anna': 'Анна',
    if (title == _refreshedTitle)
      'fp:$_dina': 'Дина'
    else
      'fp:$_boris': 'Борис',
    'fh:$_owned': 'Вера',
    'fh:$_shared': 'Глеб',
    'fr:$_request': '${l10n.beaconViewTitle}: $title',
  };
}

Finder _marker(String graphId) => find.byKey(
  TestIds.key(
    TestIds.graphNode(
      graphId.startsWith('fh:') ? graphId : graphId.substring(3),
    ),
  ),
);

Iterable<SemanticsNode> _mapButtons(WidgetTester tester) => tester.semantics
    .simulatedAccessibilityTraversal()
    .where((node) => node.getSemanticsData().identifier.startsWith(_prefix));

List<String> _checkMap(
  WidgetTester tester,
  String title, {
  bool checkMarkerRects = false,
}) {
  final issues = <String>[];
  final buttons = _mapButtons(tester).toList();
  final expected = _labels(tester, title);
  for (final MapEntry(key: id, value: name) in expected.entries) {
    final nodes = buttons.where(
      (node) => node.getSemanticsData().identifier == '$_prefix$id',
    );
    if (nodes.length != 1) {
      issues.add('$id has ${nodes.length} semantics nodes, expected one');
    } else {
      final semantics = nodes.single.getSemanticsData();
      if (!semantics.label.startsWith(name)) {
        issues.add('$id has label "${semantics.label}", expected "$name"');
      }
      if (!semantics.flagsCollection.isButton ||
          !semantics.hasAction(SemanticsAction.tap)) {
        issues.add('$id is missing an accessible button or tap action');
      }
    }
    if (checkMarkerRects) {
      final marker = _marker(id);
      if (marker.evaluate().length != 1) {
        issues.add('$id has no unique map marker');
      } else if (!tester.getRect(marker).overlaps(tester.getRect(_viewport))) {
        issues.add('$id marker is outside the visible map viewport');
      }
    }
  }
  expect(
    buttons.map((node) => node.getSemanticsData().identifier),
    everyElement(isIn(expected.keys.map((id) => '$_prefix$id'))),
    reason: 'Every map button belongs to a node in the returned field',
  );
  return issues;
}

Future<void> _withField(
  WidgetTester tester,
  Future<void> Function(
    ConstellationCubit cubit,
    Future<void> Function(String) load,
  )
  scenario, {
  bool phone = true,
}) async {
  if (phone) await usePhoneSurface(tester);
  var title = _title;
  final sent = <WireSent>[];
  await withRemoteWire(
    {},
    sent,
    (remote) async {
      final cubit = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _viewer.id,
        now: () => _now,
      ).createCubit(viewer: _viewer);

      Future<void> load(String nextTitle) async {
        title = nextTitle;
        final before = sent
            .where((call) => call.operationName == _fetch)
            .length;
        await tester.runAsync(
          () => cubit.load().timeout(const Duration(seconds: 5)),
        );
        expect(cubit.state.loadError, isNull);
        expect(
          sent.where((call) => call.operationName == _fetch).length,
          greaterThan(before),
          reason: 'The Field read reaches the GraphQL transport',
        );
        expect(cubit.state.field?.requests.single.title, nextTitle);
      }

      final semantics = tester.ensureSemantics();
      try {
        await pumpConstellationBody(
          tester,
          cubit,
          size: phone ? kPhoneSurface : const Size(1280, 800),
          stabilizeFieldChrome: false,
        );
        await scenario(cubit, load);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await cubit.close();
        semantics.dispose();
      }
    },
    responseFor: (call) async =>
        call.operationName == _fetch ? _wireField(title) : {},
  );
}

// Bounded pumping lets camera and panel animations finish in tests that
// exercise an already loaded Field.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

List<(String, String)> _labelsById(WidgetTester tester) => [
  for (final node in _mapButtons(tester))
    (node.getSemanticsData().identifier, node.label),
]..sort((a, b) => a.$1.compareTo(b.$1));

Future<List<String>> _checkDefaultZoomPanelTaps(WidgetTester tester) async {
  final issues = <String>[];
  final closeLabel = L10n.of(tester.element(_viewport))!.buttonClose;
  for (final (graphId, panelType, name) in [
    ('fp:$_anna', GraphPersonContextPanel, 'Анна'),
    ('fh:$_owned', PhantomContextPanel, 'Вера'),
    ('fh:$_shared', SharedPhantomContextPanel, 'Глеб'),
    ('fr:$_request', ConstellationRequestPreviewSheet, _title),
  ]) {
    final nodes = _mapButtons(tester).where(
      (node) => node.getSemanticsData().identifier == '$_prefix$graphId',
    );
    if (nodes.length != 1) {
      issues.add('$name has ${nodes.length} accessibility buttons');
      continue;
    }
    tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
      nodes.single.id,
      SemanticsAction.tap,
    );
    await _settle(tester);

    final panel = find.byType(panelType);
    if (find
        .descendant(of: panel, matching: find.text(name))
        .evaluate()
        .isEmpty) {
      issues.add('Accessibility tap did not open the panel for $name');
      continue;
    }
    await tester.tap(
      find.descendant(
        of: panel,
        matching: find.byTooltip(closeLabel),
      ),
    );
    await _settle(tester);
  }
  return issues;
}

void main() {
  testWidgets(
    'overlapping Field markers are labelled buttons from load through zooming',
    (
      tester,
    ) async {
      await _withField(tester, (cubit, load) async {
        await load(_title);
        await tester.pump();
        final firstFrame = _checkMap(tester, _title, checkMarkerRects: true);
        await _settle(tester);

        final anna = tester.getRect(_marker('fp:$_anna'));
        final boris = tester.getRect(_marker('fp:$_boris'));
        final gap = (anna.center - boris.center).distance;
        expect(gap, greaterThan(0));
        expect(gap, lessThan(anna.width), reason: 'The two people overlap');
        final defaultZoom = cubit.graphController.cameraScale;
        final initial = _labelsById(tester);
        final defaultIssues = _checkMap(tester, _title);
        final panelIssues = await _checkDefaultZoomPanelTaps(tester);

        final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
        await tester.tap(fit);
        await _settle(tester);
        final fitted = _labelsById(tester);
        final fitIssues = _checkMap(tester, _title);

        final fittedZoom = cubit.graphController.cameraScale;
        Future<void> zoomOut() async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(_viewport),
              scrollDelta: const Offset(0, 1000),
            ),
          );
          await tester.pump();
        }

        for (var i = 0; i < 12; i++) {
          await zoomOut();
        }
        await _settle(tester);
        final minimumZoom = cubit.graphController.cameraScale;
        expect(minimumZoom, lessThan(fittedZoom));
        expect(minimumZoom, lessThan(defaultZoom));
        await zoomOut();
        expect(cubit.graphController.cameraScale, minimumZoom);
        final visibleLabels = find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'constellation.label.',
              ),
        );
        expect(
          visibleLabels,
          findsNothing,
          reason: 'The minimum zoom hides the map lettering',
        );
        final minimum = _labelsById(tester);
        final minimumIssues = _checkMap(tester, _title);
        expect(tester.takeException(), isNull);
        expect(fitted, initial, reason: 'Fit all keeps every full label');
        expect(minimum, initial, reason: 'Zooming out keeps every full label');
        expect(
          {
            'first frame': firstFrame,
            'default zoom': defaultIssues,
            'default zoom panel taps': panelIssues,
            'fit all': fitIssues,
            'minimum zoom': minimumIssues,
          },
          equals({
            'first frame': <String>[],
            'default zoom': <String>[],
            'default zoom panel taps': <String>[],
            'fit all': <String>[],
            'minimum zoom': <String>[],
          }),
        );
      }, phone: false);
    },
  );

  testWidgets(
    'the loaded Field shows every marker and button on its first frame',
    (
      tester,
    ) async {
      await _withField(tester, (_, load) async {
        await load(_title);
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_checkMap(tester, _title, checkMarkerRects: true), isEmpty);
      });
    },
  );

  testWidgets('refresh shows the updated Field on its first frame', (
    tester,
  ) async {
    await _withField(tester, (_, load) async {
      await load(_title);
      await _settle(tester);

      await load(_refreshedTitle);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        _checkMap(tester, _refreshedTitle, checkMarkerRects: true),
        isEmpty,
      );
    });
  });
}
