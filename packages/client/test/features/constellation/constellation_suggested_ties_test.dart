@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/graph/domain/entity/edge_details.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_pattern.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/edge_stroke_recording.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _peerId = 'Upeer00000001';
const _peerName = 'Chris';
const _firstId = 'PH0123456789ab';
const _firstName = 'Anna';
const _secondId = 'PH0123456789cd';
const _secondName = 'Robin';
const _missingId = 'PH0123456789ef';
const _tieId = 'PT0123456789ab';
const _en = Locale('en');
const _ru = Locale('ru');
const _kindChoices = [
  ('Know each other', 'know_each_other'),
  ('Anna vouches for Chris', 'from_vouches_to'),
  ('Chris vouches for Anna', 'to_vouches_from'),
];

void main() {
  group('Field inspection: suggest a tie from More', () {
    for (final (size, locale) in const [
      (kPhoneSurface, _en),
      (kPhoneSurface, _ru),
      (Size(1280, 800), _en),
    ]) {
      testWidgets(
        '$size $locale offers sorted placeholders and saves from the viewer',
        (tester) async {
          final phone = size == kPhoneSurface;
          if (phone) await usePhoneSurface(tester);
          final wire = _FieldWire(reversePlaceholders: true);
          final l10n = lookupL10n(locale);
          await _withField(
            tester,
            wire,
            (cubit) async {
              expect(find.byType(AdaptiveContextOverlay), findsNothing);
              await _tap(
                tester,
                find.byKey(const Key('constellation.app_bar.more')),
                reason: 'More must be available outside Arrange mode',
              );
              await _tap(
                tester,
                find.text(l10n.suggestedTieAction),
                reason:
                    'Suggest a tie must be reachable without opening an Ego card',
              );
              final surface = find.byType(phone ? BottomSheet : Dialog);
              Finder inside(String text) =>
                  find.descendant(of: surface, matching: find.text(text));
              expect(surface, findsOneWidget);
              expect(inside(l10n.suggestedTieSheetTitle), findsOneWidget);
              final viewer = inside(cubit.viewer.shownName);
              expect(viewer, findsOneWidget);
              expect(
                tester.getTopLeft(viewer).dy,
                lessThan(
                  tester.getTopLeft(inside(l10n.suggestedTieChoosePerson)).dy,
                ),
              );
              final targets = find.descendant(
                of: surface,
                matching: find.byType(ListTile),
              );
              expect(targets, findsNWidgets(2));
              for (final (index, name) in [_firstName, _secondName].indexed) {
                expect(
                  find.descendant(
                    of: targets.at(index),
                    matching: find.text(name),
                  ),
                  findsOneWidget,
                  reason: 'Only placeholders, in name order, are offered',
                );
              }
              expect(inside(_peerName), findsNothing);
              expect(wire.creates, isEmpty);
              await _tap(tester, inside(_firstName));
              await _tap(
                tester,
                inside(
                  l10n.suggestedTieFromVouchesTo(
                    cubit.viewer.shownName,
                    _firstName,
                  ),
                ),
              );
              await _tap(tester, inside(l10n.buttonSave));
              expect(wire.creates, [
                {
                  'fromId': _viewer.id,
                  'toId': _firstId,
                  'kind': 'from_vouches_to',
                },
              ]);
              expect(surface, findsNothing);
              expect(
                find.text(l10n.suggestedTieSaved(_firstName)).hitTestable(),
                findsOneWidget,
              );
              _expectDottedEdge(tester, cubit, _viewer.id, _firstId);
            },
            locale: locale,
            appBarSize: size,
          );
        },
      );
    }
  });

  group('Suggested ties on the Field map', () {
    test('the Field repository preserves tie IDs, endpoint direction and kinds '
        'from GraphQL', () async {
      final wire = _FieldWire(
        initialTies: [
          _tie(_viewer.id, _firstId, 'know_each_other'),
          _tie(_secondId, _firstId, 'from_vouches_to', id: 'PT0123456789cd'),
        ],
      );
      final paths = <String>[];
      await withRemoteWire(
        const {},
        wire.sent,
        (remote) async {
          final field = await ConstellationRepository(remote).fetch();
          expect(paths.single, endsWith('/api/v2/graphql'));
          expect(
            field.phantoms.map((entry) => entry.id),
            containsAll([_firstId, _secondId]),
          );
          expect(
            field.ties,
            unorderedEquals([
              (
                id: _tieId,
                fromId: _viewer.id,
                toId: _firstId,
                kind: PhantomTieKind.knowEachOther,
              ),
              (
                id: 'PT0123456789cd',
                fromId: _secondId,
                toId: _firstId,
                kind: PhantomTieKind.fromVouchesTo,
              ),
            ]),
            reason:
                'The repository delivers the proposed ties from the HTTP response',
          );
          expect(
            wire.firstRequestedTieFields,
            containsAll(['id', 'fromId', 'toId', 'kind']),
          );
        },
        responseFor: wire.reply,
        selectResponse: wire.inspectRequest,
        requestPaths: paths,
      );
    });

    for (final includeMissingEnd in [false, true]) {
      testWidgets(
        includeMissingEnd
            ? 'a tie with an absent node is skipped while the other edges draw'
            : 'a suggested tie draws dotted while a trust edge keeps its stroke',
        (tester) async {
          final initialTies = [
            _tie(_firstId, _secondId, 'know_each_other'),
            if (includeMissingEnd)
              _tie(
                _firstId,
                _missingId,
                'from_vouches_to',
                id: 'PT0123456789cd',
              ),
          ];
          final wire = _FieldWire(initialTies: initialTies);
          await _withField(tester, wire, (cubit) async {
            // The map reveals the direct trust path when its peer is selected.
            await _tap(tester, _node(_peerId));
            final trust = _edgesBetween(cubit, _viewer.id, _peerId);
            expect(
              trust,
              hasLength(1),
              reason: 'The Field draws its trust edge',
            );
            expect(
              wire.creates,
              isEmpty,
              reason: 'These ties come from the initial Field read',
            );
            expect(trust.single.pattern, isNot(GraphEdgePattern.dotted));
            expect(
              _paintEdge(tester, cubit, trust.single).lineDraws,
              greaterThan(0),
            );

            expect(_node(_missingId), findsNothing);
            expect(
              cubit.graphController.edges.where(
                (edge) =>
                    {edge.source.id, edge.destination.id}.contains(_missingId),
              ),
              isEmpty,
            );
            _expectDottedEdge(tester, cubit, _firstId, _secondId);
            expect(
              cubit.graphController.edges
                  .where((edge) => edge.pattern == GraphEdgePattern.dotted)
                  .map((edge) => [edge.source.id, edge.destination.id]),
              [
                unorderedEquals([_firstId, _secondId]),
              ],
              reason: 'Only the tie with both endpoints on the Field draws',
            );
            expect(tester.takeException(), isNull);
          });
        },
      );
    }
  });

  group('Suggesting a tie from a Field node', () {
    testWidgets(
      'a suggestion from an accountless node can target other visible people',
      (tester) async {
        await _withField(tester, _FieldWire(), (_) async {
          await _openSheet(tester, _firstId);
          final realTarget = _targetChoice(tester, _peerName);
          final accountlessTarget = _targetChoice(tester, _secondName);
          expect(realTarget, findsOneWidget);
          expect(accountlessTarget, findsOneWidget);
          expect(
            _targetChoice(tester, _firstName),
            findsNothing,
            reason: 'Anna is the source and cannot be picked as a target',
          );
          await _tap(tester, accountlessTarget);
          expect(_inSheet('Anna vouches for Robin'), findsOneWidget);
        });
      },
    );

    testWidgets(
      'Field inspection: Ego opens no card and More offers only accountless targets',
      (tester) async {
        await _withField(tester, _FieldWire(), (_) async {
          expect(find.byType(AdaptiveContextOverlay), findsNothing);
          await _tap(tester, _node(_viewer.id));
          expect(find.byType(AdaptiveContextOverlay), findsNothing);
          expect(_sheet, findsNothing);
          expect(find.text('Suggest a tie'), findsNothing);
          await _tap(
            tester,
            find.byKey(const Key('constellation.app_bar.more')),
          );
          await _tap(tester, find.text('Suggest a tie'));
          expect(_sheet, findsOneWidget);
          expect(
            _inSheet(lookupL10n(_en).suggestedTieSheetTitle),
            findsOneWidget,
          );
          final target = _targetChoice(tester, _firstName);
          expect(target, findsOneWidget);
          expect(_targetChoice(tester, _secondName), findsOneWidget);
          expect(_targetChoice(tester, _peerName), findsNothing);
          expect(_targetChoice(tester, _viewer.displayName), findsNothing);
          await _tap(tester, target);
          expect(
            _inSheet('Alex vouches for Anna'),
            findsOneWidget,
            reason: 'The viewer is the source',
          );
        }, appBarSize: kPhoneSurface);
      },
    );

    for (final (label, kind) in _kindChoices) {
      testWidgets('saving "$label" sends its kind and draws the new tie', (
        tester,
      ) async {
        final wire = _FieldWire();
        await _withField(tester, wire, (cubit) async {
          await _openSheet(tester, _firstId);
          await _tap(tester, _inSheet(_peerName));
          _expectKindOrder(tester, [
            for (final (label, _) in _kindChoices) label,
          ]);
          expect(
            find.descendant(
              of: _sheet,
              matching: find.textContaining(
                RegExp('Know each other|vouches for'),
              ),
            ),
            findsNWidgets(3),
          );

          expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);
          expect(
            wire.creates,
            isEmpty,
            reason: 'Choosing a kind does not save',
          );
          await _tap(tester, _inSheet(label));
          await _tap(tester, _inSheet(lookupL10n(_en).buttonSave));

          expect(wire.creates, [
            {'fromId': _firstId, 'toId': _peerId, 'kind': kind},
          ]);
          expect(_sheet, findsNothing);
          _expectDottedEdge(tester, cubit, _firstId, _peerId);
        });
      });
    }

    testWidgets('saving a tie confirms the chosen target by name', (
      tester,
    ) async {
      final wire = _FieldWire(rejectFirstCreate: true);
      await _withField(tester, wire, (cubit) async {
        await _openSheet(tester, _firstId);
        await _tap(tester, _targetChoice(tester, _peerName));
        for (final (label, _) in _kindChoices) {
          final option = find.descendant(
            of: _sheet,
            matching: find.bySemanticsLabel(label),
          );
          await _tap(tester, option);
        }
        final save = _inSheet(lookupL10n(_en).buttonSave);
        await _tap(tester, save);
        expect(_sheet, findsOneWidget);
        expect(_inSheet('Couldn’t save the tie. Try again.'), findsOneWidget);
        expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);

        final expectedWrite = {
          'fromId': _firstId,
          'toId': _peerId,
          'kind': 'to_vouches_from',
        };
        expect(wire.creates, [expectedWrite]);
        await _tap(tester, save);
        expect(wire.creates, [expectedWrite, expectedWrite]);
        expect(_sheet, findsNothing);
        final confirmation = RegExp(
          r'(?:\bChris\b.*\b(?:saved|added|created|suggested)\b|'
          r'\b(?:saved|added|created|suggested)\b.*\bChris\b)',
          caseSensitive: false,
        );
        expect(find.textContaining(confirmation).hitTestable(), findsOneWidget);
        expect(find.bySemanticsLabel(confirmation), findsOneWidget);
      });
    });

    testWidgets('a rejected tie shows a Russian error and can be saved again', (
      tester,
    ) async {
      final wire = _FieldWire(rejectFirstCreate: true);
      await _withField(tester, wire, (cubit) async {
        await _openSheet(tester, _firstId, locale: _ru);
        await _tap(tester, _inSheet(_peerName));
        final acquainted = _arbCopy(_ru, 'suggestedTieKnowEachOther');
        expect(acquainted, isNotEmpty);
        _expectKindOrder(tester, [
          acquainted!,
          _localizedVouchLabel(
            _ru,
            'suggestedTieFromVouchesTo',
            _firstName,
            _peerName,
          ),
          _localizedVouchLabel(
            _ru,
            'suggestedTieToVouchesFrom',
            _peerName,
            _firstName,
          ),
        ]);
        await _tap(tester, _inSheet(acquainted));
        final save = _inSheet(lookupL10n(_ru).buttonSave);
        await _tap(tester, save);

        final expectedWrite = {
          'fromId': _firstId,
          'toId': _peerId,
          'kind': 'know_each_other',
        };
        expect(wire.creates, [expectedWrite]);
        expect(_sheet, findsOneWidget);
        final error = _arbCopy(_ru, 'suggestedTieCreateError');
        expect(error, isNotEmpty);
        expect(_inSheet(error!), findsOneWidget);
        expect(
          find.text('Suggested tie endpoint is unavailable'),
          findsNothing,
        );
        expect(_edgesBetween(cubit, _firstId, _peerId), isEmpty);

        await _tap(tester, save);
        expect(wire.creates, [expectedWrite, expectedWrite]);
        expect(_sheet, findsNothing);
        _expectDottedEdge(tester, cubit, _firstId, _peerId);
      }, locale: _ru);
    });
  });
}

Future<void> _withField(
  WidgetTester tester,
  _FieldWire wire,
  Future<void> Function(ConstellationCubit cubit) scenario, {
  Locale locale = _en,
  Size? appBarSize,
}) => withRemoteWire(
  const {},
  wire.sent,
  (remote) async {
    final store = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: _viewer.id,
    );
    final cubit = store.createCubit(viewer: _viewer);
    final getIt = GetIt.I
      ..pushNewScope(
        init: (scope) => scope
          ..registerSingleton<RemoteApiService>(remote)
          ..registerSingleton<RemoteRequestClient>(remote)
          ..registerSingleton<ConstellationFieldStoreCase>(store.store)
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote)),
      );
    addTearDown(getIt.popScope);

    await cubit.load().timeout(const Duration(seconds: 4));
    expect(cubit.state.loadError, isNull);
    expect(
      wire.sent.map((call) => call.operationName),
      contains('ConstellationFieldFetch'),
    );
    await pumpConstellationBody(
      tester,
      cubit,
      size: appBarSize ?? kPhoneSurface,
      locale: locale,
      disableAnimations: true,
      wrapBody: (body) => Scaffold(
        body: appBarSize == null
            ? body
            : Column(
                children: [
                  ConstellationAppBarRow(
                    legendExpanded: false,
                    onToggleLegend: () {},
                  ),
                  Expanded(child: body),
                ],
              ),
      ),
    );
    try {
      await _settle(tester);
      for (final id in [_viewer.id, _peerId, _firstId, _secondId]) {
        expect(_node(id), findsOneWidget, reason: 'The Field shows $id');
      }
      await scenario(cubit);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  },
  responseFor: wire.reply,
  errorFor: wire.reject,
  selectResponse: wire.inspectRequest,
);

Finder _node(String id) => find.byKey(
  TestIds.key(TestIds.graphNode(id.startsWith('PH') ? 'fh:$id' : id)),
);

Finder get _sheet => find.byType(BottomSheet);

Finder _inSheet(String copy) =>
    find.descendant(of: _sheet, matching: find.text(copy));

Finder _targetChoice(WidgetTester tester, String name) {
  final labels = _inSheet(name);
  final choices = {
    for (final (index, element) in labels.evaluate().indexed)
      if (tester
          .getSemantics(labels.at(index))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap))
        element,
  };
  return find.byElementPredicate(
    choices.contains,
    description: 'selectable target "$name" in the create sheet',
  );
}

void _expectKindOrder(WidgetTester tester, List<String> labels) {
  expect(labels.toSet(), hasLength(3));
  final positions = <Offset>[];
  for (final label in labels) {
    final choice = _inSheet(label);
    expect(choice, findsOneWidget, reason: 'The sheet offers "$label"');
    positions.add(tester.getTopLeft(choice));
  }
  final readingOrder = [...positions]
    ..sort(
      (a, b) => a.dy == b.dy ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy),
    );
  expect(
    positions,
    readingOrder,
    reason: 'The choices read in this order: $labels',
  );
}

String? _arbCopy(Locale locale, String key) {
  final arb =
      jsonDecode(
            File('l10n/app_${locale.languageCode}.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;
  return arb[key] as String?;
}

String _localizedVouchLabel(
  Locale locale,
  String key,
  String voucher,
  String vouchedFor,
) {
  final english = _arbCopy(_en, key);
  final translated = _arbCopy(locale, key);
  expect(english, isNotEmpty);
  expect(translated, isNotEmpty);
  // Identify each placeholder's role from the English copy. A translation
  // can order the same roles differently and still express the same direction.
  final roles = RegExp(
    r'^(\{\w+\}) vouches for (\{\w+\})$',
  ).firstMatch(english!);
  expect(roles, isNotNull, reason: '$key names both ends of the tie');
  return translated!
      .replaceAll(roles!.group(1)!, voucher)
      .replaceAll(roles.group(2)!, vouchedFor);
}

Future<void> _openSheet(
  WidgetTester tester,
  String from, {
  Locale locale = _en,
}) async {
  await _tap(tester, _node(from));
  final control = find.text(
    locale == _en
        ? 'Suggest a tie'
        : _arbCopy(locale, 'suggestedTieAction') ?? 'Предложить связь',
  );
  final panel = find.byType(PhantomContextPanel);
  expect(
    panel,
    findsOneWidget,
    reason: 'The selected node opens its context panel',
  );
  final action = find.descendant(of: panel, matching: control);
  await _tap(tester, action, reason: 'The selected node offers Suggest a tie');
  expect(_sheet, findsOneWidget);
  final title = _arbCopy(locale, 'suggestedTieSheetTitle');
  expect(title, isNotEmpty);
  expect(_inSheet(title!), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder finder, {String? reason}) async {
  expect(finder, findsOneWidget, reason: reason);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 4),
  );
  expect(tester.takeException(), isNull);
}

Iterable<EdgeDetails> _edgesBetween(
  ConstellationCubit cubit,
  String a,
  String b,
) => cubit.graphController.edges.where((edge) {
  final ends = {edge.source.id, edge.destination.id};
  return ends.contains(a) && ends.contains(b);
});

void _expectDottedEdge(
  WidgetTester tester,
  ConstellationCubit cubit,
  String from,
  String to,
) {
  final edges = _edgesBetween(cubit, from, to);
  expect(edges, hasLength(1), reason: 'The Field draws the suggested tie');
  expect(edges.single.pattern, GraphEdgePattern.dotted);
  final stroke = _paintEdge(tester, cubit, edges.single);
  expect(
    stroke.lineDraws,
    0,
    reason: 'The stroke does not join the whole pair',
  );
  expect(
    stroke.pathDraws.any((path) => path.contours > 1) || stroke.drawOps > 2,
    isTrue,
    reason: 'The mounted Field painter leaves gaps between the dots',
  );
}

RecordingEdgeCanvas _paintEdge(
  WidgetTester tester,
  ConstellationCubit cubit,
  EdgeDetails edge,
) {
  final graph = tester.widget<GraphView<NodeDetails, EdgeDetails>>(
    find.byType(GraphView<NodeDetails, EdgeDetails>),
  );
  final snapshot = cubit.graphController.renderSnapshot;
  Offset position(NodeDetails node) {
    final point = snapshot.resolvePosition(node.graphNodeId);
    expect(point, isNotNull, reason: 'The edge endpoint is on the map');
    return Offset(point!.x, point.y);
  }

  final canvas = RecordingEdgeCanvas();
  graph.edgePainter.paint(
    canvas,
    edge,
    position(edge.source),
    position(edge.destination),
  );
  return canvas;
}

Map<String, Object?> _tie(
  String from,
  String to,
  String kind, {
  String id = _tieId,
}) => {'id': id, 'fromId': from, 'toId': to, 'kind': kind};

final class _FieldWire {
  _FieldWire({
    List<Map<String, Object?>> initialTies = const [],
    this.rejectFirstCreate = false,
    this.reversePlaceholders = false,
  }) : _ties = [...initialTies];

  final bool rejectFirstCreate;
  final bool reversePlaceholders;
  final sent = <WireSent>[];
  final List<Map<String, Object?>> _ties;
  Set<String>? firstRequestedTieFields;
  final _now = DateTime.utc(2026, 11, 24, 12);

  bool _isCreate(WireSent request) =>
      request.operationName.toLowerCase() == 'phantomtiecreate';

  List<Map<String, Object?>> get creates => [
    for (final request in sent)
      if (_isCreate(request)) request.variables,
  ];

  Map<String, dynamic>? reject(WireSent request) =>
      rejectFirstCreate && _isCreate(request) && creates.length == 1
      ? {
          'message': 'Suggested tie endpoint is unavailable',
          'extensions': {'code': '1001'},
        }
      : null;

  Future<Map<String, dynamic>> reply(WireSent request) async {
    if (_isCreate(request)) {
      _ties.add({...request.variables, 'id': _tieId});
      return {'__typename': 'mutation_root', 'phantomTieCreate': _tieId};
    }
    expect(request.operationName, 'ConstellationFieldFetch');
    final data = constellationFieldWire(
      now: _now,
      viewerId: _viewer.id,
      phantoms: [
        if (reversePlaceholders)
          constellationPhantomWire(_secondId, _secondName, now: _now),
        constellationPhantomWire(_firstId, _firstName, now: _now),
        if (!reversePlaceholders)
          constellationPhantomWire(_secondId, _secondName, now: _now),
      ],
      contacts: const {_peerId: _peerName},
    );
    (data['constellationField'] as Map<String, dynamic>)['ties'] = [
      for (final tie in _ties) {'__typename': 'v2_PhantomTie', ...tie},
    ];
    return data;
  }

  // Inspect the request, then send the original JSON through Ferry and the
  // real repository mapper. No fixture logic deserializes the tie rows.
  Map<String, dynamic> inspectRequest(
    String document,
    Map<String, dynamic> data,
  ) {
    final fields = parseString(document).definitions
        .whereType<OperationDefinitionNode>()
        .single
        .selectionSet
        .selections
        .whereType<FieldNode>();
    if (data.containsKey('phantomTieCreate')) {
      expect(
        fields.map((node) => node.name.value),
        contains('phantomTieCreate'),
      );
      return data;
    }
    final field = fields.singleWhere(
      (node) => node.name.value == 'constellationField',
    );
    final tieSelection = field.selectionSet!.selections
        .whereType<FieldNode>()
        .where((node) => node.name.value == 'ties')
        .singleOrNull;
    firstRequestedTieFields ??= {
      if (tieSelection != null)
        for (final field
            in tieSelection.selectionSet!.selections.whereType<FieldNode>())
          field.name.value,
    };
    return data;
  }
}
